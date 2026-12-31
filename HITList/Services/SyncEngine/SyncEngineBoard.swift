import Foundation
import Observation
import HITListCore

/// Where the two halves of the engine's place in the app meet (round 28, wave 2): the side that runs the engine
/// (`SyncEngine`, brief 143) writes here, and the side that shows sync (the bolt, Settings → iCloud, the sync log:
/// brief 144) reads here. Neither knows the other. While a launch runs on SwiftData's mirror, as every released
/// build does, `engine` is `.mirror`, `status` is nil and nothing here changes.
@MainActor
@Observable
final class SyncEngineBoard {
    static let shared = SyncEngineBoard()

    /// Which engine syncs this launch's store.
    enum Engine: String, Sendable {
        /// SwiftData's CloudKit mirror: every released build so far.
        case mirror
        /// HITList's own engine (`dev/SYNC-ENGINE.md`).
        case own
    }

    /// What a person can ask of the engine, wired by the side that runs it. On the mirror only `move` does
    /// anything (it needs no engine); nil where nothing can run them at all (hosted tests).
    struct Actions {
        /// Fetch, then send, now ("Sync now").
        var syncNow: @MainActor () async throws -> Void
        /// Try again after `failed`, `storageFull`, `duplicates` (`SyncCore.resume`).
        var resume: @MainActor () async -> Void
        /// The answer to a purge in iCloud's settings (`SyncCore.answer`).
        var answerPurge: @MainActor (PurgeAnswer) async throws -> Void
        /// Move this device's store to the other engine (a backup first, then a relaunch); the words of what
        /// went wrong when it throws. `freshCopy` (a move back to the mirror only): the store is also set aside at
        /// the next launch, so this device downloads what the mirror's zone holds instead of sending its own
        /// (`SyncEngine.move`: every device but the first to go back).
        var move: @MainActor (Engine, _ freshCopy: Bool) async throws -> Void
        /// Check iCloud… on the engine (`SyncEngineAudit`): a sync, then every record of iCloud's read afresh and
        /// compared with this device's. The closure hears how many records have been read. Nil where it cannot run
        /// (the mirror, a pretend iCloud, the demo).
        var check: (@MainActor (@escaping @Sendable (Int) -> Void) async throws -> SyncEngineAudit.Report)? = nil
    }

    private(set) var engine: Engine = .mirror
    /// The engine's own status, exact; nil on the mirror and until the engine has started.
    private(set) var status: SyncStatus?
    private(set) var actions: Actions?
    /// While the engine is in trouble: when it asks iCloud again by itself (`SyncEngine.pumpAfter`); past while it asks.
    private(set) var nextTry: Date?
    /// How long HITList has waited for iCloud in tries it answered nothing in, since it last answered; 0 when it has.
    private(set) var unanswered: TimeInterval = 0
    /// One plain line per thing the engine did, for the sync log, with what the log keeps of it as fields; set by whoever
    /// shows the log.
    @ObservationIgnored var onLog: (@MainActor (_ line: String, _ level: SyncLogEntry.Level, _ fields: [String: String]) -> Void)?

    /// Posted on the main actor after `status` changed, for listeners that are not views.
    static let statusChanged = Notification.Name("HITList.syncEngineStatusChanged")

    /// The side that runs the engine says which engine this launch uses, once, at launch.
    func launched(_ engine: Engine, actions: Actions?) {
        self.engine = engine
        self.actions = actions
        if engine == .mirror { status = nil }
    }

    /// The store was opened for this engine, which is yet to be made: from here on the marks are its own ("Checking with
    /// iCloud…"), not those of a store without CloudKit.
    func opened(for engine: Engine) {
        if self.engine != engine { self.engine = engine }
    }

    func nextTry(_ date: Date?) {
        if nextTry != date { nextTry = date }
    }

    func unanswered(for seconds: TimeInterval) {
        if unanswered != seconds { unanswered = seconds }
    }

    func publish(_ status: SyncStatus) {
        guard self.status != status else { return }
        self.status = status
        NotificationCenter.default.post(name: Self.statusChanged, object: self)
    }

    func log(_ line: String, level: SyncLogEntry.Level = .info, fields: [String: String] = [:]) { onLog?(line, level, fields) }

    /// For tests and the Debug demo of the bolt's states: as if the engine ran and said `status`.
    func show(_ status: SyncStatus?, engine: Engine = .own, actions: Actions? = nil, nextTry: Date? = nil, unanswered: TimeInterval = 0) {
        self.engine = engine
        self.actions = actions
        self.nextTry = nextTry
        self.unanswered = unanswered
        if let status { publish(status) } else { self.status = nil }
    }
}
