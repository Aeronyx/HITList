import Foundation
import CloudKit
import OSLog

/// Keeps `SharedTasksStore` and the shared container in step (brief 51): two `CKSyncEngine`s, one on the private
/// database (lists I made) and one on the shared database (lists I joined), each with its state kept in the store's
/// file. Local edits arrive as `SharedTasksStore.Change`s and become the engines' pending changes; the engines fetch
/// and send on their own schedule (pushes, launches, the app becoming active), and every event lands back in the
/// store on the main actor.
///
/// Nothing here posts or observes what `CloudSyncMonitor` watches: no `NSPersistentCloudKitContainer`, no
/// `ModelContext`, and this container's pushes are routed here by `SharedTasksPush`.
final class SharedTasksSync: CKSyncEngineDelegate, @unchecked Sendable {
    let container: CKContainer
    /// Main actor only.
    private let store: SharedTasksStore
    /// Made once in `init`, never changed: read from any thread.
    private var engines: [SharedListScope: CKSyncEngine] = [:]
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "sharing")

    /// Main actor: whether an engine is fetching or sending, for Sharing…'s "Syncing…".
    @MainActor var onActivity: ((Bool) -> Void)?
    /// Main actor: a failure worth a line in Sharing… (nil clears it).
    @MainActor var onProblem: ((String?) -> Void)?
    @MainActor private var busy: Set<String> = []
    /// Zones iCloud refused to make this session for a reason the engine doesn't retry (brief 199): a record that then
    /// finds no zone waits with that reason rather than asking for the zone again at once.
    @MainActor private var refusedZones: [CKRecordZone.ID: SharedSendProblem] = [:]

    @MainActor
    init(container: CKContainer, store: SharedTasksStore) {
        self.container = container
        self.store = store
        for scope in SharedListScope.allCases {
            let database = scope == .owned ? container.privateCloudDatabase : container.sharedCloudDatabase
            let saved = store.engineState(for: scope).flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
            engines[scope] = CKSyncEngine(CKSyncEngine.Configuration(database: database, stateSerialization: saved, delegate: self))
        }
        store.onChanges = { [weak self] changes in self?.queue(changes) }
    }

    func engine(_ scope: SharedListScope) -> CKSyncEngine { engines[scope]! }

    /// Stops both engines (the preview switched off). Pending changes stay in the store's file for next time.
    @MainActor
    func shutDown() async {
        store.onChanges = nil
        for engine in engines.values { await engine.cancelOperations() }
    }

    // MARK: - Fetching and sending now

    /// Both engines fetch now (a push, Sharing… appearing, coming back to the app). A database fetched to its end counts
    /// as fetched once (`SharedTasksStore.markFetched`, brief 199), as does one whose only failures were per record; a
    /// fetch that reached iCloud clears the last line about a failure that wasn't a record's.
    func fetchNow() async {
        var reached = true
        for scope in SharedListScope.allCases {
            do {
                try await engine(scope).fetchChanges()
                await MainActor.run { store.markFetched(scope) }
            } catch {
                if let ck = error as? CKError, Self.isHandledPerRecord(ck) {
                    await MainActor.run { store.markFetched(scope) }
                } else {
                    reached = false
                }
                await report(error, doing: "fetch", scope: scope)
            }
        }
        if reached {
            await MainActor.run {
                onProblem?(nil)
                // iCloud answers: the tasks' own engine need not wait out its turn (round 45).
                SyncEngine.shared?.networkLives(.answer)
            }
        }
    }

    /// One engine sends what is waiting now (before leaving a list). A failure that is only some records' is resolved
    /// record by record (and a refusal kept); any other is thrown, and leaving stops on it.
    func send(_ scope: SharedListScope) async throws {
        do {
            try await engine(scope).sendChanges()
        } catch let error as CKError where Self.isHandledPerRecord(error) {
            Self.log.notice("Shared Tasks: sending before leaving had per-record results; leaving anyway")
        }
    }

    func sendNow() async {
        for scope in SharedListScope.allCases {
            do {
                try await engine(scope).sendChanges()
            } catch {
                await report(error, doing: "send", scope: scope)
            }
        }
    }

    // MARK: - Local changes

    @MainActor
    func queue(_ changes: [SharedTasksStore.Change]) {
        for change in changes {
            switch change {
            case .saveZone(let listID):
                let zoneID = SharedTasksRecords.zoneID(listID: listID, ownerName: CKCurrentUserDefaultName)
                engine(.owned).state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            case .deleteZone(let listID):
                let zoneID = SharedTasksRecords.zoneID(listID: listID, ownerName: CKCurrentUserDefaultName)
                forgetPendingChanges(in: zoneID, scope: .owned)
                engine(.owned).state.add(pendingDatabaseChanges: [.deleteZone(zoneID)])
            case .saveRecord(let ref):
                engine(ref.scope).state.add(pendingRecordZoneChanges: [.saveRecord(SharedTasksRecords.recordID(ref))])
            case .deleteRecord(let ref):
                let id = SharedTasksRecords.recordID(ref)
                engine(ref.scope).state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
                engine(ref.scope).state.add(pendingRecordZoneChanges: [.deleteRecord(id)])
            case .leave(let listID, let ownerName):
                // The share itself was deleted before the store let go of the list (`SharedTasksCenter.leave`).
                forgetPendingChanges(in: SharedTasksRecords.zoneID(listID: listID, ownerName: ownerName), scope: .joined)
            case .stopSharing, .removeParticipant:
                // Done on the server first (`SharedTasksCenter`); the member records they drop follow as deletes.
                break
            }
        }
    }

    /// Drops what an engine would still send into `zoneID` (a list deleted, left, or gone on the server).
    @MainActor
    func forgetPendingChanges(in zoneID: CKRecordZone.ID, scope: SharedListScope) {
        let state = engine(scope).state
        state.remove(pendingRecordZoneChanges: state.pendingRecordZoneChanges.filter { Self.zoneID(of: $0) == zoneID })
    }

    private static func zoneID(of change: CKSyncEngine.PendingRecordZoneChange) -> CKRecordZone.ID {
        switch change {
        case .saveRecord(let id), .deleteRecord(let id): return id.zoneID
        @unknown default: return CKRecordZone.ID()
        }
    }

    // MARK: - CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        let scope: SharedListScope = syncEngine.database.databaseScope == .shared ? .joined : .owned
        switch event {
        case .stateUpdate(let update):
            let data = try? JSONEncoder().encode(update.stateSerialization)
            await MainActor.run { store.setEngineState(data, for: scope) }

        case .accountChange(let change):
            await MainActor.run { accountChanged(change.changeType) }

        case .fetchedDatabaseChanges(let changes):
            await MainActor.run {
                store.batch {
                    for modification in changes.modifications {
                        guard let listID = SharedTasksSchema.listID(fromZoneName: modification.zoneID.zoneName) else { continue }
                        store.ensureList(listID, scope: scope, ownerName: modification.zoneID.ownerName)
                    }
                    for deletion in changes.deletions {
                        guard let listID = SharedTasksSchema.listID(fromZoneName: deletion.zoneID.zoneName) else { continue }
                        Self.log.notice("Shared Tasks: a list's zone is gone from the \(scope == .owned ? "private" : "shared", privacy: .public) database (\(String(describing: deletion.reason), privacy: .public))")
                        // A deletion wins (brief 199): nothing still queued here makes the zone again.
                        forgetPendingChanges(in: deletion.zoneID, scope: scope)
                        store.applyDeletedZone(listID)
                    }
                }
            }

        case .fetchedRecordZoneChanges(let changes):
            await MainActor.run {
                store.batch {
                    for modification in changes.modifications { apply(modification.record, scope: scope) }
                    for deletion in changes.deletions {
                        guard let listID = SharedTasksSchema.listID(fromZoneName: deletion.recordID.zoneID.zoneName) else { continue }
                        store.applyDeletedRecord(named: deletion.recordID.recordName, listID: listID)
                    }
                }
            }

        case .sentRecordZoneChanges(let sent):
            await MainActor.run { recordZoneChangesSent(sent, scope: scope) }

        case .sentDatabaseChanges(let sent):
            await MainActor.run {
                for zone in sent.savedZones { refusedZones[zone.zoneID] = nil }
                for failure in sent.failedZoneSaves {
                    Self.log.error("Shared Tasks: couldn't create a list's zone (\(failure.error.code.rawValue, privacy: .public)): \(failure.error.localizedDescription, privacy: .public)")
                    guard !Self.isRetriedByEngine(failure.error),
                          let listID = SharedTasksSchema.listID(fromZoneName: failure.zone.zoneID.zoneName) else { continue }
                    // Brief 199: its records wait with the reason instead of making the zone again in a loop.
                    let problem = Self.problem(for: failure.error.code)
                    refusedZones[failure.zone.zoneID] = problem
                    store.noteSendFailed(listID: listID, recordName: SharedTasksSchema.listRecordName, kind: .save, problem: problem)
                }
            }
            for (zoneID, error) in sent.failedZoneDeletes where error.code != .zoneNotFound {
                Self.log.error("Shared Tasks: couldn't delete \(zoneID.zoneName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }

        case .didFetchRecordZoneChanges(let done):
            guard let error = done.error else { break }
            if error.code == .zoneNotFound || error.code == .userDeletedZone,
               let listID = SharedTasksSchema.listID(fromZoneName: done.zoneID.zoneName) {
                await MainActor.run {
                    forgetPendingChanges(in: done.zoneID, scope: scope)
                    store.applyDeletedZone(listID)
                }
            } else {
                await report(error, doing: "fetch a list", scope: scope)
            }

        case .willFetchChanges:
            await setBusy(true, "\(scope.rawValue).fetch")
        case .didFetchChanges:
            await setBusy(false, "\(scope.rawValue).fetch")
        case .willSendChanges:
            await setBusy(true, "\(scope.rawValue).send")
        case .didSendChanges:
            await setBusy(false, "\(scope.rawValue).send")
        case .willFetchRecordZoneChanges:
            break
        @unknown default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope: SharedListScope = syncEngine.database.databaseScope == .shared ? .joined : .owned
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { [weak self] recordID in
            await self?.record(for: recordID, scope: scope)
        }
    }

    // MARK: - Applying events

    @MainActor
    private func record(for recordID: CKRecord.ID, scope: SharedListScope) -> CKRecord? {
        guard let listID = SharedTasksSchema.listID(fromZoneName: recordID.zoneID.zoneName) else { return nil }
        let ref = SharedTasksStore.RecordRef(listID: listID, scope: scope, ownerName: recordID.zoneID.ownerName, recordName: recordID.recordName)
        return store.valueToSend(for: ref).map(SharedTasksRecords.record(for:))
    }

    @MainActor
    private func apply(_ record: CKRecord, scope: SharedListScope) {
        let zoneID = record.recordID.zoneID
        guard let listID = SharedTasksSchema.listID(fromZoneName: zoneID.zoneName) else { return }
        let owner = zoneID.ownerName
        switch SharedTasksRecords.decode(record) {
        case .list(let fields, let systemFields):
            store.applyServerList(fields, systemFields: systemFields, listID: listID, scope: scope, ownerName: owner)
        case .task(let task):
            store.applyServerTask(task, listID: listID, scope: scope, ownerName: owner)
        case .member(let member):
            store.applyServerMember(member, listID: listID, scope: scope, ownerName: owner)
        case .share(let share):
            store.applyShare(SharedTasksRecords.shareInfo(from: share, me: store.me), listID: listID, scope: scope, ownerName: owner)
        case .other:
            break
        }
    }

    @MainActor
    private func recordZoneChangesSent(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, scope: SharedListScope) {
        store.batch {
            for record in sent.savedRecords {
                guard let listID = SharedTasksSchema.listID(fromZoneName: record.recordID.zoneID.zoneName) else { continue }
                store.applySaved(recordName: record.recordID.recordName, listID: listID, systemFields: SharedTasksRecords.systemFields(of: record))
            }
            for id in sent.deletedRecordIDs {
                guard let listID = SharedTasksSchema.listID(fromZoneName: id.zoneID.zoneName) else { continue }
                store.applyDeletionConfirmed(recordName: id.recordName, listID: listID)
            }
            for (id, error) in sent.failedRecordDeletes {
                guard let listID = SharedTasksSchema.listID(fromZoneName: id.zoneID.zoneName) else { continue }
                if error.code == .unknownItem || error.code == .zoneNotFound {
                    store.applyDeletionConfirmed(recordName: id.recordName, listID: listID)
                } else if !Self.isRetriedByEngine(error) {
                    // Kept (the task's tombstone and its unsent delete) and sent again when retrying can succeed.
                    Self.log.error("Shared Tasks: a delete failed (\(error.code.rawValue, privacy: .public)): \(error.localizedDescription, privacy: .public)")
                    store.noteSendFailed(listID: listID, recordName: id.recordName, kind: .delete, problem: Self.problem(for: error.code))
                }
            }
            for failure in sent.failedRecordSaves { saveFailed(failure, scope: scope) }
        }
    }

    /// What a failed save leads to (brief 199). Apple, `CKSyncEngine`: the engine retries `notAuthenticated`,
    /// `accountTemporarilyUnavailable`, `networkFailure`, `networkUnavailable`, `requestRateLimited`,
    /// `serviceUnavailable` and `zoneBusy` itself ("it waits for the system to be in a good state, and tries again"),
    /// and "does _not_ handle errors that require application-specific logic"; its state "removes changes from the list
    /// as it sends them, but retains any that fail due to a recoverable error". So every other failure is ours: a
    /// conflict merges, a missing record or zone follows the server, and the rest stay unsent in the store with their
    /// reason (`.park`), shown where the person looks and sent again when retrying can succeed
    /// (`SharedTasksStore.resendUnsent`), never in a loop.
    enum SaveFailureStep: Equatable {
        /// `serverRecordChanged`: merged per field with the server's copy, saved again if ours is newer.
        case merge
        /// `zoneNotFound` for a list of mine that has never reached iCloud: its zone is made, then the record again.
        case recreateZone
        /// `zoneNotFound` otherwise: the list was deleted (on another device, by its owner) or I was removed; the
        /// deletion is applied here, so the list doesn't come back.
        case applyZoneDeletion
        /// `unknownItem`: the record is gone from the server (`SharedTasksStore.applyMissingOnServer`).
        case missingOnServer
        /// `batchRequestFailed`: another record in its batch failed; this one goes again now.
        case sendAgainNow
        /// Refused for a reason the engine doesn't retry: kept unsent with why.
        case park(SharedSendProblem)
        /// The engine keeps it and tries again by itself (and the store's ledger still holds it).
        case leaveToEngine
    }

    /// `listNeverSaved`: nil when the list isn't on this device any more, else whether its list record has never
    /// reached iCloud (no system fields). `zoneRefused`: iCloud refused to make that zone this session (its reason), so
    /// the record waits with that reason instead of asking for the zone again at once.
    static func step(for code: CKError.Code, scope: SharedListScope, listNeverSaved: Bool?,
                     zoneRefused: SharedSendProblem? = nil) -> SaveFailureStep {
        switch code {
        case .serverRecordChanged: return .merge
        case .zoneNotFound, .userDeletedZone:
            guard scope == .owned, listNeverSaved == true else { return .applyZoneDeletion }
            return zoneRefused.map(SaveFailureStep.park) ?? .recreateZone
        case .unknownItem: return .missingOnServer
        case .batchRequestFailed: return .sendAgainNow
        default:
            if isRetriedByEngine(CKError(code)) || code == .operationCancelled { return .leaveToEngine }
            return .park(problem(for: code))
        }
    }

    static func problem(for code: CKError.Code) -> SharedSendProblem {
        switch code {
        case .quotaExceeded: .storageFull
        case .permissionFailure: .notAllowed
        default: .refused(code: code.rawValue)
        }
    }

    @MainActor
    private func saveFailed(_ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave, scope: SharedListScope) {
        let id = failure.record.recordID
        guard let listID = SharedTasksSchema.listID(fromZoneName: id.zoneID.zoneName) else { return }
        let step = Self.step(for: failure.error.code, scope: scope, listNeverSaved: store.list(listID).map { $0.systemFields == nil },
                             zoneRefused: refusedZones[id.zoneID])
        switch step {
        case .merge:
            // Someone saved first: merge per field and, if anything of ours is newer, save again on their change tag.
            if let server = failure.error.serverRecord { apply(server, scope: scope) }
        case .recreateZone:
            // The zone wasn't created yet: create it, then this record again.
            engine(.owned).state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: id.zoneID))])
            engine(.owned).state.add(pendingRecordZoneChanges: [.saveRecord(id)])
        case .applyZoneDeletion:
            Self.log.notice("Shared Tasks: a save found its list's zone gone; the deletion is applied here")
            forgetPendingChanges(in: id.zoneID, scope: scope)
            store.applyDeletedZone(listID)
        case .missingOnServer:
            store.applyMissingOnServer(recordName: id.recordName, listID: listID)
        case .sendAgainNow:
            engine(scope).state.add(pendingRecordZoneChanges: [.saveRecord(id)])
        case .park(let problem):
            Self.log.error("Shared Tasks: iCloud refused \(id.recordName, privacy: .public) (\(failure.error.code.rawValue, privacy: .public)): \(failure.error.localizedDescription, privacy: .public); kept to send again")
            store.noteSendFailed(listID: listID, recordName: id.recordName, kind: .save, problem: problem)
        case .leaveToEngine:
            break
        }
    }

    /// The account changed (the engine has emptied its own pending lists): the store keeps aside what the previous
    /// account never sent and puts back what this one had kept aside, which is handed to the engines again.
    @MainActor
    private func accountChanged(_ change: CKSyncEngine.Event.AccountChange.ChangeType) {
        switch change {
        case .signIn(let user):
            store.accountChanged(to: user.recordName)
        case .switchAccounts(_, let user):
            store.accountChanged(to: user.recordName)
        case .signOut:
            store.accountChanged(to: nil)
        @unknown default:
            return
        }
        store.resendUnsent()
    }

    // MARK: - Status

    /// Brief 199: the end of a send no longer clears the last failure's line (it erased a refused save's line within
    /// the same send). Refused records keep theirs in the store; other lines clear when a fetch reaches iCloud.
    @MainActor
    private func setBusy(_ on: Bool, _ key: String) {
        if on { busy.insert(key) } else { busy.remove(key) }
        onActivity?(!busy.isEmpty)
    }

    @MainActor
    private func report(_ error: Error, doing what: String, scope: SharedListScope? = nil) {
        if let ck = error as? CKError, Self.isHandledPerRecord(ck) {
            // A conflict or a missing record: already resolved record by record in the engine's events.
            Self.log.notice("Shared Tasks: \(what, privacy: .public) finished with per-record results: \(error.localizedDescription, privacy: .public)")
            return
        }
        Self.log.error("Shared Tasks: couldn't \(what, privacy: .public): \(error.localizedDescription, privacy: .public)")
        if let ck = error as? CKError, Self.isRetriedByEngine(ck), ck.code != .notAuthenticated { return }
        onProblem?(Self.describe(error, scope: scope))
    }

    /// A send or fetch that "fails" only because some records did (a conflict merged and saved again, a record
    /// deleted elsewhere): `sentRecordZoneChanges` / `didFetchRecordZoneChanges` deal with each one.
    static func isHandledPerRecord(_ error: CKError) -> Bool {
        [.partialFailure, .serverRecordChanged, .batchRequestFailed, .unknownItem, .zoneNotFound, .userDeletedZone].contains(error.code)
    }

    /// Errors CKSyncEngine retries by itself (its documentation's list, quoted at `SaveFailureStep`), and a cancelled
    /// operation (the switch turned off): nothing to show beyond "Syncing…".
    static func isRetriedByEngine(_ error: CKError) -> Bool {
        [.networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited, .operationCancelled,
         .notAuthenticated, .accountTemporarilyUnavailable].contains(error.code)
    }

    /// A short line for Sharing…. Brief 199: full storage is worded for whoever reads it (`scope` .owned: my own
    /// storage; .joined: the owner's).
    ///
    /// Round 45: never CloudKit's own sentence, which names a domain and a number (`CloudErrorWords`).
    static func describe(_ error: Error, scope: SharedListScope? = nil) -> String {
        guard let code = CloudErrorWords.code(of: error) else {
            let reason = SyncState.shortReason(for: error)
            return reason == SyncState.networkReason ? unreachable : reason
        }
        switch code {
        case .notAuthenticated: return "Sign in to iCloud to use Shared Tasks."
        case .accountTemporarilyUnavailable: return SharedTasksAccount.notReadyYet.sentence ?? couldNot(code)
        case .networkFailure, .networkUnavailable, .serverResponseLost: return unreachable
        case .quotaExceeded:
            switch scope {
            case .owned?: return "Your iCloud storage is full, so changes to Shared Tasks can't reach iCloud."
            case .joined?: return "The owner's iCloud storage is full, so changes to these shared tasks can't reach iCloud."
            case nil: return "iCloud storage is full, so changes to Shared Tasks can't reach iCloud."
            }
        case .participantMayNeedVerification: return "Open the invitation link again to confirm it's you."
        case .permissionFailure: return "You can't change this list any more."
        default: return couldNot(code)
        }
    }

    static let unreachable = "Can't reach iCloud. Changes to Shared Tasks go as soon as it answers."
    private static func couldNot(_ code: CKError.Code) -> String { "Shared Tasks can't sync just now: \(CloudErrorWords.plain(code))." }
}

/// What the iCloud account's status means for Shared Tasks (brief 199). Apple, `CKAccountStatus.temporarilyUnavailable`:
/// "Don't delete any cached data and don't enqueue any CloudKit operations … use the CKAccountChanged notification to
/// listen for when the status changes to available."
enum SharedTasksAccount: Equatable {
    case available
    /// No iCloud account on this device: "Sign in".
    case signedOut
    /// Screen Time or a device profile keeps the app from iCloud.
    case restricted
    /// Signed in but not ready (or not known yet): wait for the account to change, keep everything.
    case notReadyYet

    init(_ status: CKAccountStatus) {
        switch status {
        case .available: self = .available
        case .noAccount: self = .signedOut
        case .restricted: self = .restricted
        default: self = .notReadyYet
        }
    }

    /// Whether nothing can be added (quick add and the move say `sentence`).
    var isMissing: Bool { self == .signedOut || self == .restricted }

    /// The line Sharing… shows; nil when available.
    var sentence: String? {
        switch self {
        case .available: nil
        case .signedOut: "Sign in to iCloud to use Shared Tasks."
        case .restricted: "iCloud is restricted on this device, so Shared Tasks can't sync."
        case .notReadyYet: "iCloud isn't ready on this device yet. Shared Tasks will sync once it is."
        }
    }
}
