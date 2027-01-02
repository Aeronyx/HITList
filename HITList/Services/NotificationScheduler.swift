import Foundation
import UserNotifications
import SwiftData
import OSLog
#if os(iOS)
import UIKit
#endif

/// Schedules a local notification for each upcoming task with a reminder of its own, at its due time or its reminder
/// offset before it ("!15mb": "in 15 min · Haircut"; see `NotificationPlan`), and one more at a task's own reminder
/// moment, dated or not ("!15m", `TaskItem.reminderDate`, brief 48); a task with a time and nothing more only while
/// Settings → Reminders → "Tasks with a time" is on (brief 214; a Flipboard switch's time is its reminder). It keeps the pending
/// set current when anything is saved here, tasks arrive from another device, the clock or time zone
/// changes, or the day rolls over (`triggers`).
enum NotificationScheduler {
    static let enabledKey = "notifications.enabled"
    /// userInfo key holding the task's UUID string.
    static let taskIDKey = "taskID"

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "notifications")

    /// Settings → Reminders' first switch, "Reminders" (it was "Notify at due time" until brief 214). Unset until a
    /// person switches it, answers the first reminder's question, or the system's permission is found granted here
    /// with nothing ever chosen (`adoptGrantedPermission`).
    static var isEnabled: Bool {
        get { AppGroup.defaults.bool(forKey: enabledKey) }
        set { AppGroup.defaults.set(newValue, forKey: enabledKey) }
    }

    // MARK: - Settings → Reminders' two switches (brief 214)

    /// Settings → Reminders as a pass reads them (brief 214).
    struct Settings: Equatable {
        /// "Reminders": while it is off, no task notifies (the morning summary is a switch of its own).
        var remindersOn: Bool
        /// "Tasks with a time": a task with a time and no reminder of its own notifies at its time too.
        var everyTimedTask: Bool
        /// "Default reminder", in minutes before the time: offered, and read, only while `everyTimedTask` is on (0
        /// otherwise). A task's own offset wins over it.
        var defaultOffsetMinutes: Int

        init(remindersOn: Bool, everyTimedTask: Bool, defaultOffsetMinutes: Int = 0) {
            self.remindersOn = remindersOn
            self.everyTimedTask = everyTimedTask
            self.defaultOffsetMinutes = everyTimedTask ? max(0, defaultOffsetMinutes) : 0
        }

        /// Copy diagnostics' words (brief 214, review C): "reminders on, tasks with a time off".
        var diagnosticsWords: String {
            "reminders \(remindersOn ? "on" : "off"), tasks with a time \(everyTimedTask ? "on" : "off")"
        }

        init(defaults: UserDefaults = AppGroup.defaults) {
            self.init(remindersOn: defaults.bool(forKey: NotificationScheduler.enabledKey),
                      everyTimedTask: NotificationScheduler.remindsEveryTimedTask(defaults: defaults),
                      defaultOffsetMinutes: defaults.object(forKey: Preferences.defaultReminderOffsetMinutes) as? Int
                        ?? Preferences.defaultReminderOffsetDefault)
        }
    }

    /// The tasks' part of a pass's plan: nothing while Reminders is off; otherwise `NotificationPlan.make` with the
    /// two switches. The plan is made whole on every pass and `NotificationPlan.diff` removes each pending request it no
    /// longer holds, so a timed task's request from before "Tasks with a time" went off (or before 0.9.23) is gone
    /// after the first pass (brief 214, item 5). The plan applies the default reminder itself: applied to the tasks
    /// beforehand, it would read as an offset of their own.
    static func reminderPlan(tasks: [NotificationPlan.Item], settings: Settings, now: Date,
                             limit: Int = NotificationPlan.defaultLimit,
                             alreadyScheduled: Set<String> = [], calendar: Calendar = .current,
                             arrivals: [UUID: NotificationPlan.Arrival] = [:]) -> NotificationPlan {
        guard settings.remindersOn else { return NotificationPlan(requests: [], droppedCount: 0) }
        return NotificationPlan.make(tasks: tasks, now: now, limit: limit, alreadyScheduled: alreadyScheduled,
                                     defaultOffsetMinutes: settings.defaultOffsetMinutes, calendar: calendar,
                                     arrivals: arrivals, everyTimedTask: settings.everyTimedTask)
    }

    /// "Tasks with a time": whether a task with a time and no reminder of its own notifies at its time too. The stored
    /// choice; before this device's carry-over has run (`carryOverTimedTasks`), what the carry-over will say: on where
    /// Reminders is on. (Every launch but a test host's runs the carry-over first, so only tests read that.)
    static func remindsEveryTimedTask(defaults: UserDefaults = AppGroup.defaults) -> Bool {
        if let stored = defaults.object(forKey: Preferences.remindEveryTimedTask) as? Bool { return stored }
        guard !defaults.bool(forKey: Preferences.remindEveryTimedTaskCarriedOver) else {
            return Preferences.remindEveryTimedTaskDefault
        }
        return defaults.bool(forKey: enabledKey)
    }

    /// Whether the person switched Reminders off here, by hand or with a no to the first reminder's question (brief 214,
    /// review B3). Never chosen is not off: the first reminder will ask.
    static func remindersSwitchedOff(defaults: UserDefaults = AppGroup.defaults) -> Bool {
        (defaults.object(forKey: enabledKey) as? Bool) == false
    }

    static func setRemindsEveryTimedTask(_ on: Bool, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(on, forKey: Preferences.remindEveryTimedTask)
    }

    /// Once a device, the first time 0.9.23 runs (brief 214, item 4). Before it every timed task reminded while the one
    /// switch was on, so where `notifications.enabled` is on now, "Tasks with a time" starts on and nobody loses a
    /// reminder by updating; everywhere else it starts off, as for everyone new. `bootstrap` runs it before anything
    /// here may change `notifications.enabled` (the first reminder's question, `adoptGrantedPermission`, Settings).
    /// True if it ran now.
    @discardableResult
    static func carryOverTimedTasks(defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard !defaults.bool(forKey: Preferences.remindEveryTimedTaskCarriedOver) else { return false }
        if defaults.object(forKey: Preferences.remindEveryTimedTask) == nil, defaults.bool(forKey: enabledKey) {
            defaults.set(true, forKey: Preferences.remindEveryTimedTask)
        }
        defaults.set(true, forKey: Preferences.remindEveryTimedTaskCarriedOver)
        return true
    }

    /// Whether Reminders comes on by itself (brief 214, item 2): nobody ever switched it on or off here, nor answered the
    /// first reminder's question, and the system's permission is already granted (Settings' test notification, the
    /// morning summary or the badge asked for it, or a restore brought it). A no, or the switch turned off by hand, is
    /// stored, so it is kept.
    static func turnsOnByPermission(everChosen: Bool, authorization: UNAuthorizationStatus) -> Bool {
        guard !everChosen else { return false }
        switch authorization {
        case .authorized, .provisional: return true
        default: return false
        }
    }

    /// Switches Reminders on when `turnsOnByPermission` says so; true if it did. Asks the center nothing (and reads it
    /// only once) when the person ever chose, so most passes stop at the first line.
    @MainActor
    @discardableResult
    static func adoptGrantedPermission(center: some PermissionAsking, defaults: UserDefaults = AppGroup.defaults) async -> Bool {
        guard defaults.object(forKey: enabledKey) == nil else { return false }
        let status = await center.authorizationStatus()
        // Read again after the wait: Settings may have been switched meanwhile.
        guard turnsOnByPermission(everChosen: defaults.object(forKey: enabledKey) != nil, authorization: status) else {
            return false
        }
        defaults.set(true, forKey: enabledKey)
        log.notice("Reminders on: notifications were already allowed here, and reminders were never switched on or off")
        return true
    }

    static func requestPermission() async -> Bool {
        await whileAsking {
            do {
                return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                return false
            }
        }
    }

    /// The system's notification question is on its way or on screen (brief 209, review 4): on the Mac the app stays in
    /// front under it, so the location question's screen probe reads this and waits (`LaunchScreenProbe`).
    @MainActor static var isAskingForPermission: Bool { askingForPermission > 0 }
    @MainActor private static var askingForPermission = 0

    /// Runs `ask` with `isAskingForPermission` true throughout.
    static func whileAsking<T: Sendable>(_ ask: () async -> T) async -> T {
        await MainActor.run { askingForPermission += 1 }
        let answer = await ask()
        await MainActor.run { askingForPermission -= 1 }
        return answer
    }

    // MARK: - The first reminder

    /// Set once HITList has asked for notifications because of a task's own reminder, whatever the answer.
    static let askedAtFirstReminderKey = "notifications.askedAtFirstReminder"

    /// Whether to ask for notifications now (round 32, review 153). Reminders were off until someone found Settings →
    /// Reminders, while quick add happily said "Fires 10:45 AM": a person who gives a task a reminder expects it to
    /// fire. So the first time a task with a reminder of its own is saved, on a device where reminders were never
    /// switched on or off and iOS was never asked, HITList asks; a yes switches reminders on. Once only: any answer,
    /// here or in Settings, ends it.
    ///
    /// Only while a person can see the question (`inFront`): a pass that runs with the app woken in the background (a
    /// push, a widget) cannot show it, and an answer of "no" that nobody gave would have switched reminders off for
    /// good, the question marked as asked (round 35). Such a pass asks nothing and marks nothing; the next one in
    /// front asks.
    static func shouldAskAtFirstReminder(everChosen: Bool, alreadyAsked: Bool, authorization: UNAuthorizationStatus,
                                         hasOwnReminder: Bool, inFront: Bool = true) -> Bool {
        inFront && !everChosen && !alreadyAsked && authorization == .notDetermined && hasOwnReminder
    }

    /// Whether the app is where a person can answer a system question: on iOS, not in the background. The Mac asks
    /// with a banner that shows over whatever is in front.
    @MainActor
    static var isInFront: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState != .background
        #else
        true
        #endif
    }

    /// Whether any open task has a reminder of its own ("!15m", a reminder moment), as against the default offset
    /// every timed task may take from Settings. A Flipboard switch's time is its reminder (brief 214, review A4), so a
    /// timed switch counts: the first reminder's question is put for it too, or a new person's switch never rings.
    @MainActor
    static func hasOwnReminder(in context: ModelContext) -> Bool {
        var own = FetchDescriptor<TaskItem>(predicate: #Predicate { task in
            task.isCompleted == false && (task.reminderOffsetMinutes != nil || task.reminderDate != nil)
        })
        own.fetchLimit = 1
        return ((try? context.fetchCount(own)) ?? 0) > 0 || hasTimedSwitch(in: context)
    }

    @MainActor
    private static func askAtFirstReminderIfNeeded(context: ModelContext, defaults: UserDefaults = AppGroup.defaults) async {
        // Never under the hosted tests: a system prompt has no place in a test run, and a test's container may be
        // gone by the time a detached reschedule reaches here (a fetch on its context then traps in SwiftData; seen
        // in round 32 on the iPhone suite).
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let everChosen = defaults.object(forKey: enabledKey) != nil
        let alreadyAsked = defaults.bool(forKey: askedAtFirstReminderKey)
        guard !everChosen, !alreadyAsked, isInFront else { return }
        guard await authorizationStatus() == .notDetermined else { return }
        // Asked again after the wait above: the app may have been left meanwhile.
        guard shouldAskAtFirstReminder(everChosen: everChosen, alreadyAsked: alreadyAsked,
                                       authorization: .notDetermined, hasOwnReminder: hasOwnReminder(in: context),
                                       inFront: isInFront) else { return }
        defaults.set(true, forKey: askedAtFirstReminderKey)
        let granted = await requestPermission()
        isEnabled = granted
        log.notice("Asked for notifications at the first task with a reminder: \(granted ? "allowed" : "not allowed", privacy: .public)")
    }

    // MARK: - A device whose settings came from another (brief 209)

    /// What the restored device's ask needs of the notification center, so its tests pass a fake: never the real
    /// center from a test.
    protocol PermissionAsking {
        func authorizationStatus() async -> UNAuthorizationStatus
        func requestAuthorization() async -> Bool
    }

    /// The system's own center.
    struct SystemPermissionAsking: PermissionAsking {
        func authorizationStatus() async -> UNAuthorizationStatus { await NotificationScheduler.authorizationStatus() }
        func requestAuthorization() async -> Bool { await NotificationScheduler.requestPermission() }
    }

    /// What a reschedule settles before it plans: Reminders on by a permission already granted (brief 214), then the
    /// questions, the first reminder's (round 32) and the restored device's (brief 209), in that order. `reschedule`
    /// passes the system's center; the tests a fake.
    @MainActor
    static func askBeforeReschedule(context: ModelContext, reason: String, center: some PermissionAsking,
                                    latch: OnceLatch) async {
        await adoptGrantedPermission(center: center)
        await askAtFirstReminderIfNeeded(context: context)
        await askOnRestoredDeviceIfNeeded(context: context, reason: reason, center: center, latch: latch,
                                          remindersOn: isEnabled, everyTimedTask: remindsEveryTimedTask(),
                                          inFront: { isInFront }, refused: { isEnabled = false })
    }

    /// Once a run: set when the restored device's ask has been put.
    @MainActor
    final class OnceLatch {
        var done = false
    }

    @MainActor private static let restoredAsk = OnceLatch()

    /// Whether to ask now on a device whose settings say reminders are on while the system was never asked here
    /// (brief 209, review item 6). A phone restored from another device's backup brings back the App Group's settings
    /// (`notifications.enabled`, and the first reminder's "asked" mark) but not the system's permission: Settings showed
    /// reminders on and none ever went off. So, once, at the moment a first reminder would be asked for: a save made
    /// here (never the launch or the app coming forward, whatever else ran with them) that leaves a task to remind,
    /// with the app in front and the system's permission still undecided.
    static func shouldAskOnRestoredDevice(remindersOn: Bool, authorization: UNAuthorizationStatus, inFront: Bool,
                                          reason: String, hasSomethingToRemind: Bool, askedThisRun: Bool) -> Bool {
        remindersOn && authorization == .notDetermined && inFront && !askedThisRun && hasSomethingToRemind
            && isAPersonsSave(reason)
    }

    /// A reschedule's reasons (`triggers`, folded by the debounce as "import, local change") name a person's save made
    /// here ("local change": a task inserted or changed, not by the engine: `saveReason`), and nothing but saves and
    /// imports came with it: not the launch, the app coming forward, or a calendar change (the day's roll-over saves
    /// tasks by itself at midnight).
    static func isAPersonsSave(_ reason: String) -> Bool {
        let reasons = Set(reason.components(separatedBy: ", "))
        return reasons.contains("local change")
            && reasons.isSubset(of: ["local change", "local change without a task", "sync save", "import"])
    }

    /// Whether any open task has a time, which reminds while Reminders and "Tasks with a time" are on (brief 214).
    @MainActor
    static func hasTimedTask(in context: ModelContext) -> Bool {
        var timed = FetchDescriptor<TaskItem>(predicate: #Predicate { task in
            task.isCompleted == false && task.hasDueTime == true && task.dueDate != nil
        })
        timed.fetchLimit = 1
        return ((try? context.fetchCount(timed)) ?? 0) > 0
    }

    /// Whether any open Flipboard switch has a time, which reminds while Reminders is on whatever "Tasks with a time"
    /// says (brief 214). A switch is told by its label, so the fetch takes the open timed repeats only and asks each.
    @MainActor
    static func hasTimedSwitch(in context: ModelContext) -> Bool {
        let repeats = FetchDescriptor<TaskItem>(predicate: #Predicate { task in
            task.isCompleted == false && task.hasDueTime == true && task.dueDate != nil && task.recurrence != nil
        })
        return ((try? context.fetch(repeats)) ?? []).contains(where: Flipboard.isMember)
    }

    /// Asks once if `shouldAskOnRestoredDevice` says so. A yes lets this reschedule plan the reminders; a no switches
    /// Reminders off (`refused`), as the Settings switch and the first reminder's question do (review 5 of brief 209).
    /// A task with a time and no reminder of its own counts only while "Tasks with a time" is on (`everyTimedTask`,
    /// brief 214): otherwise it has nothing to remind, unless it is a Flipboard switch, whose time is its reminder.
    /// True if it asked.
    @MainActor
    @discardableResult
    static func askOnRestoredDeviceIfNeeded(context: ModelContext, reason: String, center: some PermissionAsking,
                                            latch: OnceLatch, remindersOn: Bool, everyTimedTask: Bool = true,
                                            inFront: @MainActor () -> Bool,
                                            refused: @MainActor () -> Void) async -> Bool {
        // The cheap checks first: most reschedules stop here without a fetch or a call to the center.
        guard remindersOn, !latch.done, inFront(), isAPersonsSave(reason) else { return false }
        let something = hasOwnReminder(in: context) || (everyTimedTask && hasTimedTask(in: context))
        guard something else { return false }
        let status = await center.authorizationStatus()
        // Asked again after the wait above: the app may have been left meanwhile.
        guard shouldAskOnRestoredDevice(remindersOn: remindersOn, authorization: status, inFront: inFront(),
                                        reason: reason, hasSomethingToRemind: something,
                                        askedThisRun: latch.done) else { return false }
        latch.done = true
        let granted = await center.requestAuthorization()
        if !granted { refused() }
        log.notice("Asked for notifications: reminders were on and this device was never asked: \(granted ? "allowed" : "not allowed", privacy: .public)")
        return true
    }

    // MARK: - Settings: status, pending summary, test

    /// The identifier of Settings' test notification; rescheduling leaves it alone.
    static let testIdentifier = "HITList.test"
    static let testDelay: TimeInterval = 5

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Settings' "Scheduled" row: "12 · next 10:45 AM" (`NotificationStatus.pendingText`). Not the icon's number at midnight, which
    /// reminds nobody.
    static func pendingSummary(now: Date = Date()) async -> String {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
            .filter { !NotificationPlan.isBadgeOnly($0.identifier) }
        return NotificationStatus.pendingText(fireDates: NotificationStatus.fireDates(pending), now: now)
    }

    /// Schedules one notification `testDelay` seconds out in the reminder category, so it shows Complete
    /// and Snooze (which do nothing for it: it has no task). Asks for permission first if never asked.
    static func sendTest() async -> NotificationTestResult {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .denied: return .denied
        case .notDetermined:
            guard await requestPermission() else { return .denied }
        default: break
        }
        let content = UNMutableNotificationContent()
        content.title = "in 15 min · Test reminder"
        content.body = "This is how a HITList reminder looks"
        content.sound = .default
        content.categoryIdentifier = NotificationResponder.categoryIdentifier
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: testDelay, repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: testIdentifier, content: content, trigger: trigger))
            log.notice("Test notification scheduled for \(Int(testDelay)) s from now")
            return .scheduled
        } catch {
            log.error("Test notification failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Bootstrap and triggers

    @MainActor private static var container: ModelContainer?
    @MainActor private static var responder: NotificationResponder?
    @MainActor private static var observers: [NSObjectProtocol] = []
    @MainActor private static let debouncer = Debouncer(delay: .seconds(2))
    /// Why the debounced reschedule will run, for the log.
    @MainActor private static var debouncedReasons: Set<String> = []

    /// Call once at launch, before the app finishes launching, so notification actions that launch the
    /// app in the background reach the delegate. Everything here works without a scene: CloudKit pushes
    /// wake the app in the background (`remote-notification` mode) and the import hook fires there.
    ///
    /// Stands down when this launch does not own the device's state (`ModelContainerFactory.ownsDeviceState`: the
    /// real store's own launch, never a process that hosts tests): a Debug build on the Mac (its own
    /// HITList-Development.store) shares the pending reminders and the badge with the TestFlight app (one bundle ID),
    /// and rescheduling from its other tasks removed every real reminder until the TestFlight app ran again.
    ///
    /// A launch that owns them says so once in the sync log (`ownershipNotice`, brief 198), so a launch without that
    /// line beside its own `[launch]` line planned no reminders and set no badge. (A 0.9.21 launch, or a log trimmed past
    /// the line, has none either. The backups read their own defaults; the day's backup says itself it was written.)
    @MainActor
    static func bootstrap(container: ModelContainer, isMainStore: Bool = ownsReminders) {
        guard self.container == nil else { return }
        defer { LaunchTiming.mark("reminders") }
        // Brief 214: first, before anything here may change `notifications.enabled`. In this launch's own settings
        // suite (a side store's are its own); never in a process that hosts tests, whose suite the tests share.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, carryOverTimedTasks() {
            log.notice("Tasks with a time: \(remindsEveryTimedTask() ? "on, as reminders were on before" : "off", privacy: .public) (carried over once)")
        }
        guard isMainStore else {
            log.notice("Reminders stand down: this run uses \(ModelContainerFactory.openedStoreDescription, privacy: .public); the pending reminders and the badge are HITList.store's")
            return
        }
        CloudSyncMonitor.shared.write(.launch, ownershipNotice, level: .notice)
        self.container = container
        let responder = NotificationResponder(container: container)
        self.responder = responder
        let center = UNUserNotificationCenter.current()
        center.delegate = responder
        center.setNotificationCategories([NotificationResponder.category, NotificationResponder.summaryCategory])

        CalendarChange.shared.start()
        observers = observeTriggers { scheduleReschedule(reason: $0) }
        scheduleReschedule(reason: "launch")
    }

    /// Whether the pending reminders and the icon's number are this launch's to plan: `ModelContainerFactory.ownsDeviceState`. A
    /// simulator is nobody's: a Debug build there may on a side store as well when it is told to (`-ownReminders YES`: the screen
    /// tests of the number, and a look at it).
    static var ownsReminders: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "ownReminders"), !ModelContainerFactory.hostsTests { return true }
        #endif
        return ModelContainerFactory.ownsDeviceState
    }

    /// The sync log's line from a launch whose reminders and badge are its own (brief 198): only what `bootstrap`'s own
    /// rule proves (round 1, review finding 7). No path, no task.
    static var ownershipNotice: String {
        "Reminders and badge: this launch owns \(ModelContainerFactory.mainStoreName)'s"
    }

    /// What makes the pending set stale, with the reason each is logged under: another device's change (an
    /// import), any change made here (a local save: a task added, completed, deleted, moved or edited from
    /// any list, row menu, popout or the Flipboard, so no call site can forget), and the calendar: the zone, the
    /// clock, the day, iOS's significant time change (brief 82: the app's one source, `CalendarChange`, which
    /// re-reads the zone first and logs under the system's reason). The 2 s debounce folds a burst (typing a
    /// title saves on every keystroke) into one pass.
    @MainActor
    static var triggers: [(name: Notification.Name, reason: String)] {
        [
            (.cloudKitImportSucceeded, "import"),
            (ModelContext.didSave, "local change"),
            (CalendarChange.didChange, "calendar changed"),
        ]
    }

    /// Calls `handle` with a trigger's reason each time one is posted in `center`, on the main actor. A calendar
    /// change says which (`CalendarChange.reasonKey`: "time zone", "day changed", ...).
    @MainActor
    static func observeTriggers(in center: NotificationCenter = .default,
                                _ handle: @escaping @MainActor (String) -> Void) -> [NSObjectProtocol] {
        triggers.map { trigger in
            guard trigger.name == ModelContext.didSave else {
                return center.addObserver(forName: trigger.name, object: nil, queue: .main) { note in
                    let reason = note.userInfo?[CalendarChange.reasonKey] as? String ?? trigger.reason
                    MainActor.assumeIsolated { handle(reason) }
                }
            }
            // A save is told apart on the posting thread (no queue), while the saving context still has the author
            // it saved with (brief 209, review 1): the engine's own saves are tasks from iCloud, not a person's.
            return center.addObserver(forName: trigger.name, object: nil, queue: nil) { note in
                let reason = saveReason(note)
                if Thread.isMainThread {
                    MainActor.assumeIsolated { handle(reason) }
                } else {
                    Task { @MainActor in handle(reason) }
                }
            }
        }
    }

    /// The reason a save is logged and judged under (brief 209): "sync save" for HITList's own engine's saves (tasks
    /// that came from iCloud), "local change" for a save made here that inserted or changed a task (a person's: quick
    /// add, a row, the editor, Siri, the share sheet, the ring), and "local change without a task" for the rest (a
    /// Group, a label, a filter, a deletion only). Every one of them reschedules; only "local change" is a person's
    /// moment (`isAPersonsSave`).
    nonisolated static func saveReason(_ note: Notification) -> String {
        if (note.object as? ModelContext)?.author == SwiftDataSyncStore.author { return "sync save" }
        let taskEntity = String(describing: TaskItem.self)
        let touched = [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers].contains { key in
            (note.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []).contains { $0.entityName == taskEntity }
        }
        return touched ? "local change" : "local change without a task"
    }

    /// Reschedules once triggers stop arriving for 2 s (imports come in bursts, one event per zone).
    @MainActor
    private static func scheduleReschedule(reason: String) {
        guard let container else { return }
        debouncedReasons.insert(reason)
        beginBackgroundGrace()
        debouncer.schedule {
            let reasons = debouncedReasons.sorted().joined(separator: ", ")
            debouncedReasons.removeAll()
            Task { @MainActor in
                await reschedule(context: container.mainContext, reason: reasons)
                if debouncedReasons.isEmpty { endBackgroundGrace() }
            }
        }
    }

    // A background wake for a CloudKit push ends when the import does; ask for the extra seconds the
    // debounce and the reschedule need. macOS doesn't suspend background apps this way.
    #if os(iOS)
    @MainActor private static var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    @MainActor
    private static func beginBackgroundGrace() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Reschedule reminders") {
            MainActor.assumeIsolated { endBackgroundGrace() }
        }
    }

    @MainActor
    private static func endBackgroundGrace() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
    #else
    private static func beginBackgroundGrace() {}
    private static func endBackgroundGrace() {}
    #endif

    // MARK: - Rescheduling

    @MainActor private static var isRescheduling = false
    @MainActor private static var rerunReasons: Set<String> = []

    /// Brings the pending set in line with `NotificationPlan`: the soonest 60 incomplete, timed tasks due in
    /// the next 14 days (plus a summary if more; fewer by the changes of the icon's number that are planned with them),
    /// changing only what differs, and puts the number on the icon. Calls that arrive while one is running are folded into a single rerun, so passes never interleave.
    /// Does nothing when this launch does not own the device's state (see `bootstrap`).
    @MainActor
    static func reschedule(context: ModelContext, reason: String = "app",
                           isMainStore: Bool = ownsReminders) async {
        guard isMainStore else { return }
        await askBeforeReschedule(context: context, reason: reason, center: SystemPermissionAsking(), latch: restoredAsk)
        guard !isRescheduling else {
            rerunReasons.insert(reason)
            return
        }
        isRescheduling = true
        var reason = reason
        while true {
            await performReschedule(context: context, reason: reason)
            guard !rerunReasons.isEmpty else { break }
            reason = rerunReasons.sorted().joined(separator: ", ")
            rerunReasons.removeAll()
        }
        isRescheduling = false
    }

    /// Open switches never flipped (no date yet): due now, so today's when they opted in, though the fetch for
    /// dated tasks misses them.
    @MainActor
    private static func undatedSwitches(in context: ModelContext, now: Date) -> [NotificationPlan.Item] {
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { task in
            task.isCompleted == false && task.dueDate == nil && task.recurrence != nil
        })
        return ((try? context.fetch(descriptor)) ?? []).map { NotificationPlan.Item($0, now: now) }.filter(\.isSwitch)
    }

    static let fingerprintKey = "fingerprint"
    static let dueKey = "due"
    /// userInfo key of a "from now" reminder (`NotificationPlan.Request.Kind.reminder`): the moment it was for.
    static let reminderKey = "remindAt"
    /// `NotificationPlan.ledgerKey`s of reminders this device has scheduled, so a late one never repeats.
    static let ledgerKey = "notifications.scheduledKeys"
    @MainActor private static var loggedDenied = false

    @MainActor
    private static func performReschedule(context: ModelContext, reason: String) async {
        let center = UNUserNotificationCenter.current(), began = TapWatch.shared.now
        let now = Date()
        let calendar = Calendar.current
        let summaryOn = Preferences.isMorningSummaryOn
        let badgeOn = Preferences.isBadgeOn
        let settings = Settings()

        // Every open dated task: the badge and the morning summary count untimed ones too; reminders
        // need a time, or a reminder moment of their own ("!15m", dated or not). Nothing is fetched when all
        // three are off (as before this setting existed).
        var open: [NotificationPlan.Item] = []
        if settings.remindersOn || summaryOn || badgeOn {
            let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { task in
                task.isCompleted == false && (task.dueDate != nil || task.reminderDate != nil)
            })
            do {
                open = try context.fetch(descriptor).map { NotificationPlan.Item($0, now: now, calendar: calendar) }
            } catch {
                log.error("Reschedule fetch failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        let dated = open.filter { $0.dueDate != nil }
        // What the badge and the summary count, as Today shows it (brief 64): yours, every switch (one that opted in
        // is today's once due, an undated one too; brief 72), and the open shared tasks with a date.
        let counted = summaryOn || badgeOn
            ? NotificationPlan.todayItems(own: dated + undatedSwitches(in: context, now: now), shared: SharedRows.shared.open)
            : []
        let badge = badgeOn ? BadgePlan.make(tasks: counted, now: now, includingOverdue: Preferences.badgeIncludesOverdue,
                                             calendar: calendar) : .none
        TapWatch.shared.note("reminders", since: began)
        let allowed = await center.notificationSettings()
        if IconBadge.standing(allowed.authorizationStatus, badges: allowed.badgeSetting) == .shows { await IconBadge.show(badge.count) }
        #if os(iOS)
        let badgeRequests = NotificationPlan.badgeRequests(badge)
        #else
        let badgeRequests: [NotificationPlan.Request] = [] // the Dock's number is the running app's (`IconBadge`)
        #endif

        // Settings' test notification is not the plan's to manage.
        let pending = await center.pendingNotificationRequests().filter { $0.identifier != testIdentifier }
        guard settings.remindersOn || summaryOn || !badgeRequests.isEmpty else {
            if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier)) }
            log.info("Rescheduled (\(reason, privacy: .public)): reminders off, removed \(pending.count) pending")
            return
        }
        switch allowed.authorizationStatus {
        case .denied:
            if !loggedDenied {
                loggedDenied = true
                log.notice("Notification permission is denied; nothing scheduled")
            }
            return
        case .notDetermined:
            log.info("Notification permission not requested yet; nothing scheduled (\(reason, privacy: .public))")
            #if os(iOS)
            BadgeQuestion.look(count: badge.count) {
                _ = await requestPermission()
                await reschedule(context: context, reason: "the badge's question")
            }
            #endif
            return
        default:
            break
        }

        // The tasks whose time reminds (brief 214: `Settings`), with Settings' default reminder, for the ledger's seed.
        let items = dated.filter(\.hasDueTime).filter { $0.remindsAtItsTime(everyTimedTask: settings.everyTimedTask) }
            .map { $0.withDefaultOffset(settings.defaultOffsetMinutes) }
        // What the plan reads: the timed tasks, and every task with a reminder moment of its own. (All of them, so a
        // banner already delivered for an open timed task stays: `staleDelivered`.)
        let planned = open.filter { ($0.hasDueTime && $0.dueDate != nil) || $0.reminderDate != nil }
        // No ledger yet (first run of this build): count tasks that just became due as announced, so
        // upgrading doesn't re-announce reminders build 1 already delivered.
        var ledger = AppGroup.defaults.stringArray(forKey: ledgerKey).map(Set.init) ?? Set(items.compactMap { item in
            guard let due = item.dueDate, let remindAt = item.remindAt, remindAt <= now,
                  due >= now.addingTimeInterval(-NotificationPlan.lateGrace) else { return nil }
            return NotificationPlan.ledgerKey(taskID: item.id, dueDate: remindAt)
        })
        // The Stream ring's captures of the last hour come with when they were said (round 3: what fell due before
        // they arrived goes off now).
        var plan = reminderPlan(tasks: planned, settings: settings, now: now,
                                limit: NotificationPlan.defaultLimit - badgeRequests.count, alreadyScheduled: ledger,
                                calendar: calendar, arrivals: NotificationPlan.arrivals(now: now))
        // One more request at most (61 + 1 stays under the system's 64), its text computed now.
        let summary = summaryOn
            ? NotificationPlan.summaryRequest(tasks: counted, at: Preferences.morningSummaryTime, now: now, calendar: calendar)
            : nil
        plan = NotificationPlan(requests: plan.requests + (summary.map { [$0] } ?? []) + badgeRequests, droppedCount: plan.droppedCount)
        let pendingFingerprints = Dictionary(
            pending.map { ($0.identifier, $0.content.userInfo[fingerprintKey] as? String ?? "") },
            uniquingKeysWith: { first, _ in first })
        let diff = plan.diff(pending: pendingFingerprints)

        // Remove stale first so adding never pushes past the system's 64-request cap (it drops the latest
        // silently). Requests that are still wanted stay pending throughout; changed ones are replaced in place.
        if !diff.remove.isEmpty { center.removePendingNotificationRequests(withIdentifiers: diff.remove) }
        var failed: Set<String> = []
        for request in diff.add {
            do {
                try await center.add(systemRequest(for: request, now: now, calendar: calendar))
            } catch {
                failed.insert(request.identifier)
                log.error("Adding reminder failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        for request in plan.requests where !failed.contains(request.identifier) {
            if let key = request.ledgerKey { ledger.insert(key) }
            // The moments it stands in for are gone with it (round 37, brief 181).
            ledger.formUnion(request.standsFor)
        }
        AppGroup.notes.set(NotificationPlan.prunedLedger(ledger, now: now).sorted(), forKey: ledgerKey)

        let delivered = await center.deliveredNotifications().map { note in
            let info = note.request.content.userInfo
            return NotificationPlan.Delivered(identifier: note.request.identifier,
                                              dueDate: (info[dueKey] as? Double).map(Date.init(timeIntervalSince1970:)),
                                              reminderDate: (info[reminderKey] as? Double).map(Date.init(timeIntervalSince1970:)))
        }
        let stale = NotificationPlan.staleDelivered(delivered, tasks: planned)
            + delivered.map(\.identifier).filter(NotificationPlan.isBadgeOnly) // nothing of them shows; none is kept either
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }

        let overdue = diff.add.filter { $0.kind == .overdue }.count
        log.info("""
            Rescheduled (\(reason, privacy: .public)): \(plan.requests.count) wanted, +\(diff.add.count) \
            −\(diff.remove.count), \(overdue) overdue now, \(plan.droppedCount) over the limit, \
            \(stale.count) delivered cleared\(summaryLog(summary, on: summaryOn), privacy: .public)
            """)
    }

    // MARK: - Account change (brief 42)

    /// What clearing for an account change needs from `UNUserNotificationCenter`, so tests use a fake: the
    /// test host shares the bundle ID, and with it the pending reminders, of the TestFlight app on the Mac.
    protocol Clearing {
        func removeAllPendingNotificationRequests()
        func removeAllDeliveredNotifications()
        func setBadgeCount(_ newBadgeCount: Int) async throws
    }

    /// The iCloud account changed or signed out (`AccountSwitch`): every pending reminder and the morning
    /// summary (they name the previous account's tasks), the delivered ones in Notification Center, the
    /// badge, and the ledger of task ids already announced. The next import's reschedule adds the new
    /// account's reminders. A reschedule waiting in the debounce still runs, against the purged store.
    /// `notice`: where its line goes (the app's log when nil); a test passes its own and reads it.
    @MainActor
    static func clearForAccountChange(center: Clearing = UNUserNotificationCenter.current(),
                                      defaults: UserDefaults = AppGroup.defaults,
                                      notice: (@MainActor (String) -> Void)? = nil) async {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        do {
            try await center.setBadgeCount(0)
        } catch {
            log.error("Clearing the badge failed: \(error.localizedDescription, privacy: .public)")
        }
        #if os(macOS)
        if isDeviceCenter(center) { await IconBadge.show(0) }
        #endif
        defaults.removeObject(forKey: ledgerKey)
        let line = accountChangeNotice(isDeviceCenter: isDeviceCenter(center))
        if let notice { notice(line) } else { log.notice("\(line, privacy: .public)") }
    }

    /// Whether `center` is the device's own notification center rather than a test's.
    static func isDeviceCenter(_ center: Clearing) -> Bool { center is UNUserNotificationCenter }

    /// The log's line after clearing for an account change (brief 198, review 5): the device's center keeps 0.9.21's
    /// words; a test's own center says so, so a test run never writes the line that says the device's reminders went.
    static func accountChangeNotice(isDeviceCenter: Bool) -> String {
        isDeviceCenter
            ? "Account changed: pending and delivered reminders, the badge and the ledger cleared"
            : "Account changed (a test's center): its reminders, badge and ledger cleared; the device's were not touched"
    }

    static func summaryLog(_ summary: NotificationPlan.Request?, on: Bool) -> String {
        guard on else { return "" }
        guard let summary else { return "; morning summary skipped (nothing due)" }
        // Its time only: the body names tasks, which no log line carries (brief 159).
        return "; morning summary at \(summary.triggerDate.formatted(date: .abbreviated, time: .shortened))"
    }

    /// In `HITList/Resources/Sounds`: every sample is 0.
    static let silence = "silence.caf"

    static func systemRequest(for request: NotificationPlan.Request, now: Date, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        if let badge = request.badge {
            // The number and nothing else: without words there is nothing to show, and passive plays nothing.
            content.badge = NSNumber(value: badge)
            content.interruptionLevel = .passive
            // iOS throws a request away that brings only a 0 ("it will not notify user on delivery", 27.2), so the one that takes the
            // number off carries a sound as well: 50 ms of silence.
            if badge == 0 { content.sound = UNNotificationSound(named: UNNotificationSoundName(silence)) }
            content.userInfo = [fingerprintKey: request.fingerprint]
            return UNNotificationRequest(identifier: request.identifier, content: content,
                                         trigger: calendarTrigger(for: request.triggerDate, calendar: calendar, isWallClock: request.isWallClock))
        }
        content.title = request.title
        content.body = request.body
        content.sound = .default
        var userInfo: [String: Any] = [fingerprintKey: request.fingerprint]
        if let taskID = request.taskID {
            content.categoryIdentifier = NotificationResponder.categoryIdentifier
            userInfo[taskIDKey] = taskID.uuidString
        } else if request.kind == .morningSummary {
            content.categoryIdentifier = NotificationResponder.summaryCategoryIdentifier
        }
        if let due = request.dueDate { userInfo[dueKey] = due.timeIntervalSince1970 }
        if request.kind == .reminder, let at = request.reminderDate { userInfo[reminderKey] = at.timeIntervalSince1970 }
        content.userInfo = userInfo
        let trigger = request.triggerDate <= now ? nil : calendarTrigger(for: request.triggerDate, calendar: calendar)
        return UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger)
    }

    /// Pinned to the time zone, so it fires at the same instant the app shows as due even if the zone
    /// changes before the reschedule that follows the change runs. `isWallClock`: not pinned, so that midnight is
    /// midnight where the iPhone is by then.
    static func calendarTrigger(for date: Date, calendar: Calendar, isWallClock: Bool = false) -> UNCalendarNotificationTrigger {
        var comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        if !isWallClock {
            comps.calendar = calendar
            comps.timeZone = calendar.timeZone
        }
        return UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
    }
}

extension UNUserNotificationCenter: NotificationScheduler.Clearing {}
