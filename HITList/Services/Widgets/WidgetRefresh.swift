import Foundation
import OSLog
#if os(iOS)
import BackgroundTasks
import UIKit
#endif

/// Widgets that stay true without being asked (brief 81, rule 6): the moments the app gets to run in the background end
/// in a fresh snapshot, the outbox drained, and a reload.
///
/// - **A silent push** (another device's change): the push handler waits for the import it triggers (`ImportWaiter`),
///   then calls `settle()` before telling the system it is done. Before 0.9.2 the snapshot followed the import only
///   through the writer's debounce, which ran after the handler had returned and the app had been suspended again, so
///   the widgets heard of the change only at the next launch.
/// - **The background refresh**: iPhone and iPad, a `BGAppRefreshTask` (`identifier`, Info.plist's
///   `BGTaskSchedulerPermittedIdentifiers`, SwiftUI's `.backgroundTask(.appRefresh)` in `HITListApp`), asked for an hour
///   ahead at the first activation, each time the app goes to the background and as each run begins; the system decides
///   when, and whether, it runs. It waits a little for CloudKit to import (an app launched for it imports as at any
///   launch), then settles and plans the reminders and the badge again (`Steps`). The Mac app keeps running with its
///   window closed and gets pushes; `NSBackgroundActivityScheduler` adds an hourly settle, timed by the system around
///   sleep and power.
@MainActor
enum WidgetRefresh {
    static let identifier = "com.trammells.hitlist.widget-refresh"
    /// How soon after one run the next is asked for.
    static let interval: TimeInterval = 3600
    /// How long a refresh waits for CloudKit's import (the system allows about 30 s).
    static let importWait: Duration = .seconds(15)

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "widgets")
    private static var observers: [NSObjectProtocol] = []
    private static var askedSinceLaunch = false
    #if os(macOS)
    private static var activity: NSBackgroundActivityScheduler?
    #endif

    /// From `HITListApp.init`, after the snapshot writer and the completion center.
    static func start() {
        #if os(iOS)
        // Never from `init` itself: a submit there, before launch has finished, hung the app's launch (iOS 27
        // simulator, 2026-11-10: no first frame, and a widget's tap never reached `perform`). The first activation and
        // each trip to the background ask instead.
        let center = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated {
                    guard note.name == UIApplication.didEnterBackgroundNotification || !askedSinceLaunch else { return }
                    askedSinceLaunch = true
                    schedule()
                }
            })
        }
        #else
        let scheduler = NSBackgroundActivityScheduler(identifier: identifier)
        scheduler.repeats = true
        scheduler.interval = interval
        scheduler.tolerance = interval / 4
        scheduler.qualityOfService = .utility
        scheduler.schedule { completion in
            Task { @MainActor in
                await settle(waitForMerge: false, reason: "Mac background activity")
                completion(.finished)
            }
        }
        activity = scheduler
        #endif
    }

    /// After an import, a push or a refresh: the import's changes merged into the store's context (a moment after the
    /// event ends), the outbox drained (a tap completed elsewhere resolves; an export may have finished), the snapshot
    /// written now and the widgets reloaded, and the tasks on the Lock Screen brought up to date.
    static func settle(waitForMerge: Bool = true, reason: String = "push") async {
        if waitForMerge { try? await Task.sleep(for: .seconds(1)) }
        WidgetCompletionCenter.shared?.drain()
        ShareInbox.shared?.drain() // brief 90: a push or a refresh also makes what was shared while the app slept
        StreamInbox.shared?.checkSoon(.woken) // brief 176: and asks the ring's relay, holding its own background time
        let wrote = WidgetSnapshotWriter.shared.writeNow()
        #if os(iOS)
        await LiveTaskCenter.shared?.look() // brief 236: and what is on the Lock Screen
        #endif
        log.notice("widgets settled after a \(reason, privacy: .public): snapshot \(wrote ? "written" : "unchanged", privacy: .public) (pid \(ProcessInfo.processInfo.processIdentifier))")
    }

    #if os(iOS)
    /// Asks the system for a refresh an `interval` from now (one request stands at a time; a new one replaces it).
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(interval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The simulator has no background refresh, and Settings → General → Background App Refresh can be off.
            log.info("widget refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// What one refresh does, in its order (`run`); the tests run it with steps of their own.
    struct Steps {
        var askForTheNext: @MainActor () -> Void
        /// Waits for iCloud's changes; what came of it, for the log.
        var hear: @MainActor () async -> String
        var settle: @MainActor () async -> Void
        var planReminders: @MainActor () async -> Void
        /// When it began and what was heard.
        var ended: @MainActor (Date, String) -> Void

        @MainActor static let live = Steps(
            askForTheNext: schedule,
            hear: hearFromICloud,
            settle: { await WidgetRefresh.settle(reason: "background refresh") },
            // Also when nothing came: the badge counts another day after midnight, and the plan reaches 14 days ahead.
            planReminders: {
                guard let context = try? IntentStore.context() else { return }
                await NotificationScheduler.reschedule(context: context, reason: "background refresh")
            },
            ended: { started, heard in
                LastRun(ended: Date(), took: Date().timeIntervalSince(started)).keep()
                CloudSyncMonitor.shared.write(.note, "Background refresh after \(SyncLogFormat.duration(Date().timeIntervalSince(started))): \(heard)")
            })
    }

    /// The refresh itself (`HITListApp`'s `.backgroundTask`). The next one is asked for before anything that takes time:
    /// asked for last, a run that iOS cut short (it allows about 30 s) was the last one until the app was opened again.
    static func run(_ steps: Steps? = nil) async {
        let steps = steps ?? .live
        let started = Date()
        steps.askForTheNext()
        let heard = await steps.hear()
        await steps.settle()
        await steps.planReminders()
        steps.ended(started, heard)
    }

    private static func hearFromICloud() async -> String {
        if ModelContainerFactory.isCloudKitEnabled {
            return "import \(await CloudSyncMonitor.shared.nextImport(after: Date(), within: importWait))"
        }
        if let engine = SyncEngine.shared {
            // Brief 143: on HITList's own engine, a fetch and a send within the refresh's time (which mostly launches the app:
            // the engine is still starting then, and its start ends with the sync that is waited for).
            return "the sync engine \(await engine.syncWithin(importWait.seconds, reason: "the background refresh").words)"
        }
        return "sync off"
    }

    /// When the last refresh ran to its end on this device, for the troubleshooting rows (`SyncDetails`).
    struct LastRun: Equatable {
        static let key = "widgetRefresh.lastRun"

        var ended: Date
        var took: TimeInterval

        func keep(in defaults: UserDefaults = AppGroup.defaults) {
            defaults.set([ended.timeIntervalSinceReferenceDate, took], forKey: Self.key)
        }

        static func read(from defaults: UserDefaults = AppGroup.defaults) -> LastRun? {
            guard let kept = defaults.array(forKey: key) as? [Double], kept.count == 2 else { return nil }
            return LastRun(ended: Date(timeIntervalSinceReferenceDate: kept[0]), took: kept[1])
        }
    }
    #endif
}
