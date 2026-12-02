import Foundation
import OSLog
#if os(macOS)
import AppKit
#endif

/// A stretch of sync trouble: when it began and the words of its first trouble.
struct SyncTroubleSpan: Codable, Equatable {
    var since: Date
    /// "Sync paused: iCloud needs you to sign in again".
    var cause: String
    /// Kept from an earlier launch of this store: the app quit (or was relaunched) in between.
    var relaunched = false
}

/// Watches the raw sync state for stretches of trouble (offline, an error, signed out or restricted, stuck) and, when
/// one ends, gives the line the sync log ends it with: "Sync recovered after 21 s" (brief 78: George's blip of
/// 2026-11-10 ended without a word in the log). A stretch survives a relaunch, kept in the app group's defaults for
/// the store, and then ends only with a sync newer than its start ("…, after a relaunch"). Pure but for those defaults.
struct SyncTroubleTracker {
    /// A stretch shorter than this ends without a line (a Wi-Fi hand-over), unless a relaunch came in between.
    static let minimum: TimeInterval = 5
    static let key = "sync.troubleSpan"

    private let defaults: UserDefaults?
    private let storeName: String
    private(set) var span: SyncTroubleSpan?

    /// `defaults` nil: nothing is kept across launches (tests).
    init(defaults: UserDefaults? = nil, storeName: String = ModelContainerFactory.storeName) {
        self.defaults = defaults
        self.storeName = storeName
        if let data = defaults?.data(forKey: keyName), var saved = try? JSONDecoder().decode(SyncTroubleSpan.self, from: data) {
            saved.relaunched = true
            span = saved
        }
    }

    private var keyName: String { CloudSyncMonitor.syncTimeKey(Self.key, storeName: storeName) }

    /// A raw state at `now`. Returns the recovery line when a stretch worth a line just ended.
    mutating func observe(_ state: SyncState, at now: Date) -> (message: String, fields: [String: String])? {
        if state.showsTrouble {
            if span == nil {
                span = SyncTroubleSpan(since: now, cause: state.summary(now: now))
                save()
            }
            return nil
        }
        guard case .synced(let syncedAt) = state, let ended = span else { return nil }
        // After a relaunch the remembered "Synced 3 min ago" proves nothing: wait for a sync of this launch.
        if ended.relaunched, syncedAt <= ended.since { return nil }
        span = nil
        save()
        let lasted = now.timeIntervalSince(ended.since)
        guard lasted >= Self.minimum || ended.relaunched else { return nil }
        let message = "Sync recovered after \(SyncLogFormat.duration(lasted))" + (ended.relaunched ? ", after a relaunch" : "")
        return (message, ["cause": ended.cause, "since": ended.since.formatted(date: .omitted, time: .standard)])
    }

    private func save() {
        guard let defaults else { return }
        if let span, let data = try? JSONEncoder().encode(span) {
            defaults.set(data, forKey: keyName)
        } else {
            defaults.removeObject(forKey: keyName)
        }
    }
}

/// Getting a stuck sync going again (brief 25, item 6).
///
/// CloudKit's mirroring runs one request at a time. On Nov 1 an import started at 18:51:54 in the
/// TestFlight Mac app and never ended; every later export was refused ("a request is already pending",
/// NSCocoaErrorDomain 134417) until George quit at 18:59:31, and the task made at 18:56 reached iCloud
/// only at the next launch, 16 hours later. Nothing in SwiftData can cancel or restart that request; a
/// new process sets the mirroring up afresh and exported everything within a second every time. So when
/// `SyncWatchdog` says an event has stalled, Settings → iCloud offers to relaunch (Mac) or explains how
/// to reopen the app (iPhone).
enum SyncRecovery {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "sync")

    /// The relaunching instance's pid and when it asked, in the app group's defaults: the App Sandbox
    /// drops the arguments and environment of an app opened through NSWorkspace, so the handoff goes
    /// through the shared defaults instead.
    static let pidKey = "sync.relaunchFromPid"
    static let atKey = "sync.relaunchAt"
    /// A handoff older than this is stale (the relaunch failed, or another build launched instead).
    static let handoffLifetime: TimeInterval = 30

    #if os(macOS)
    /// Opens a new instance of this app and quits this one once it is running. The new instance waits
    /// for this one to exit before it opens the store (`waitForPreviousInstance`), so the store is
    /// never open in two processes. Calls `failed` when no new instance appeared within 10 s.
    /// What the sync log says when nothing else is named: Settings → iCloud's relaunch of a stuck sync.
    static let stuckSyncReason = "Relaunching to restart a stuck sync"

    /// `reason`: the sync log's line (brief 186: Update and Restart names its own).
    @MainActor
    static func relaunch(defaults: UserDefaults = AppGroup.defaults, reason: String = stuckSyncReason,
                         failed: @escaping @MainActor () -> Void) {
        let me = ProcessInfo.processInfo.processIdentifier
        CloudSyncMonitor.shared.write(.note, reason, level: .notice)
        defaults.set(Int(me), forKey: pidKey)
        defaults.set(Date(), forKey: atKey)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let ourBundle = Bundle.main.bundleURL
        let requestedAt = Date()
        let before = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        NSWorkspace.shared.openApplication(at: ourBundle, configuration: configuration) { _, error in
            if let error { log.error("Relaunch failed: \(error.localizedDescription, privacy: .public)") }
        }
        Task { @MainActor in
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                if let new = others.first(where: {
                    !$0.isTerminated && isNewInstance(pid: $0.processIdentifier, bundleURL: $0.bundleURL, launchDate: $0.launchDate,
                                                      me: me, ourBundleURL: ourBundle, requestedAt: requestedAt, pidsBefore: before)
                }) {
                    if pathDiffers(new.bundleURL, from: ourBundle) {
                        log.notice("Relaunch: the new instance runs from \(new.bundleURL?.path ?? "an unknown place", privacy: .public), not \(ourBundle.path, privacy: .public)")
                    }
                    NSApplication.shared.terminate(nil)
                    return
                }
            }
            defaults.removeObject(forKey: pidKey)
            defaults.removeObject(forKey: atKey)
            CloudSyncMonitor.shared.write(.note, "Relaunch: no new instance appeared", level: .error)
            failed()
        }
    }
    #endif

    /// Whether a running instance (of our bundle id) is the one this relaunch asked for: another process, not running
    /// before the request and, where the system says when, started no earlier than a second before it (review 1 of
    /// brief 186, item 8). "Not running before" is what keeps out a copy already running beside this one (an agent's
    /// Debug build); the bundle's path is not required, since a path spelled another way (a link, App Translocation)
    /// would leave two processes on one store. The relaunch logs when it differs (`pathDiffers`).
    static func isNewInstance(pid: Int32, bundleURL: URL?, launchDate: Date?, me: Int32, ourBundleURL: URL,
                              requestedAt: Date, pidsBefore: Set<Int32>) -> Bool {
        guard pid != me, !pidsBefore.contains(pid) else { return false }
        if let launchDate { return launchDate >= requestedAt.addingTimeInterval(-1) }
        return true
    }

    /// Whether an instance's bundle is somewhere else than ours, as paths (said in the log, never a reason to wait).
    static func pathDiffers(_ bundleURL: URL?, from ourBundleURL: URL) -> Bool {
        guard let bundleURL else { return true }
        return bundleURL.standardizedFileURL.resolvingSymlinksInPath().path != ourBundleURL.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// The pid of the instance that asked for this launch, if it asked within `handoffLifetime`. The
    /// handoff is consumed by whichever instance reads it first.
    static func previousInstance(defaults: UserDefaults, now: Date = Date(),
                                 me: Int32 = ProcessInfo.processInfo.processIdentifier) -> Int32? {
        guard let pid = defaults.object(forKey: pidKey) as? Int else { return nil }
        let at = defaults.object(forKey: atKey) as? Date
        defaults.removeObject(forKey: pidKey)
        defaults.removeObject(forKey: atKey)
        guard let at, abs(now.timeIntervalSince(at)) < handoffLifetime, Int32(pid) != me else { return nil }
        return Int32(pid)
    }

    /// Called in `HITListApp.init` once the store's suffix is settled (`SyncStoreGuard.isolateDevelopmentStore`; the
    /// handoff is read from this store's settings): an instance relaunched by `relaunch` waits (up to 10 s)
    /// for the one that launched it to exit. Returns how long it waited, or nil when it wasn't relaunched.
    @discardableResult
    static func waitForPreviousInstance(defaults: UserDefaults = AppGroup.defaults) -> TimeInterval? {
        #if os(macOS)
        guard let pid = previousInstance(defaults: defaults) else { return nil }
        let start = Date()
        while let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, Date().timeIntervalSince(start) < 10 {
            Thread.sleep(forTimeInterval: 0.05)
        }
        return Date().timeIntervalSince(start)
        #else
        return nil
        #endif
    }
}
