import Foundation
import OSLog
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif

/// Moving a device's store from one engine to the other (`dev/SYNC-ENGINE.md` section 11; `SyncEngineBoard.Actions.move`).
///
/// The store file itself never changes hands: the next launch opens the same file with the mirror or without it. In
/// order: a backup and, moving to the engine, the copy of it kept before the new sync (either one not written, nothing
/// moves: the move throws), the preference (`SyncEngineSwitch`), then the relaunch. A
/// crash between the two leaves either the old engine with a backup written or the new preference, which the next
/// launch reads. **Rows that share an `id` are not merged here** (round 39, brief 201): while the move runs the
/// container is still the mirror's, and on the mirror such rows are never merged (`Deduplicator.run` says why: two
/// devices that each keep "their own" of two equal rows delete the item everywhere). The engine merges them itself,
/// with the mirror off, before its brain reads anything (`SyncEngine.start`). The engine's ledger needs nothing: a
/// store that comes back to the engine after time on the mirror keeps its file, so its ledger is still bound to it,
/// and the brain's compare finds whatever the mirror brought or changed meanwhile as changed here, as it finds any
/// write.
///
/// **The way back** (rehearsed in round 32 on CloudKit Development, two stores): the first device to go back keeps
/// its file, and the mirror, reopened, sends everything that changed while it was off (SwiftData records history on
/// a store open without the mirror; the mirror's own audit agreed on the second launch). **Every other device must
/// come back with a fresh copy** (`freshCopy`): an item made on the engine has no record of the mirror's on any
/// device, so each device that came back with its own file would send it as a record of its own, and every device
/// would then hold it twice (seen: 21 tasks where 19 were right). A fresh copy downloads what the first device sent.
/// What a device changed on the engine and had not yet synced when it takes a fresh copy is in its backup only.
extension SyncEngine {
    enum MoveError: Error, LocalizedError, Equatable {
        /// The store could not be opened and the app runs on an empty one: nothing to move.
        case inMemory
        /// The move is made; the app must be opened again to run on the other engine (iPhone, iPad, and a side store on
        /// the Mac, which a relaunch through the system would not reopen: the sandbox drops its environment).
        case reopenToFinish(SyncEngineBoard.Engine)

        var errorDescription: String? {
            switch self {
            case .inMemory: return "This device's data couldn't be opened, so there is nothing to move."
            case .reopenToFinish(let engine):
                // The app finishes a waiting move itself (`SyncEngineMoveFinish`); a side store on the Mac, which a
                // relaunch would not reopen, is the one case left to the person.
                let name = engine == .own ? "the new sync" : "the earlier sync"
                #if os(macOS)
                return "Ready: quit HITList and open it again to finish moving to \(name)."
                #else
                return "Ready: HITList finishes moving to \(name) the next time you leave it."
                #endif
            }
        }
    }

    /// The copy kept before the new sync ("HITList before the new sync <day>.json") could not be written, so nothing was
    /// moved (round 39, brief 201, from brief 198). Not a `MoveError`: the hand move's row reads every `MoveError` but
    /// `inMemory` as "made, waiting for a reopen", and this one moved nothing. Its words follow "Nothing moved:" in
    /// Settings and "The move to the new sync didn't happen:" in the sync log.
    struct KeptCopyNotWritten: Error, LocalizedError, Equatable {
        var errorDescription: String? { "the copy of this device's tasks kept before the new sync couldn't be saved." }
    }

    private static let moveLog = Logger(subsystem: "com.trammells.hitlist", category: "sync")

    /// Moves this store to `engine` and relaunches (the Mac's real store) or asks to be reopened (`reopenToFinish`).
    /// Nothing happens when the store is already on `engine` and no move is waiting. A move that was asked for and
    /// is still waiting for the app to be reopened (the iPhone) is taken back by moving to the engine this launch
    /// runs on: the preference is put back and nothing else is needed, because nothing else had changed.
    static func move(to engine: SyncEngineBoard.Engine, container: ModelContainer,
                     storeName: String = ModelContainerFactory.storeName, defaults: UserDefaults = AppGroup.defaults,
                     current: SyncEngineBoard.Engine = SyncEngineSwitch.current,
                     freshCopy: Bool = false,
                     backUp: @MainActor (ModelContext) throws -> URL? = { try SyncRepair.backUp(context: $0) },
                     account: @MainActor () -> String? = { CloudSyncMonitor.shared.accountKey },
                     relaunch: Bool = true) async throws {
        guard engine != current else {
            if SyncEngineSwitch.nextEngine(storeName: storeName, defaults: defaults) != engine {
                SyncEngineSwitch.setPreference(engine, storeName: storeName, defaults: defaults)
                SyncEngineMoveFinish.rememberAccount(nil, storeName: storeName, defaults: defaults)
                // A waiting move that asked for a fresh copy is taken back whole: without this the store was still set
                // aside at the next launch, on the engine it never left (brief 167's finding).
                if ModelContainerFactory.requestedReset(in: defaults) == storeName {
                    defaults.removeObject(forKey: ModelContainerFactory.resetLocalStoreKey)
                }
                // A waiting move to the new sync that a person cancels is their word, as a move back is: without
                // this the app made the same move again by itself at the mirror's next change (brief 172).
                if engine == .mirror { defaults.set(true, forKey: SyncEngineAutoMove.stayKey(storeName)) }
                moveLog.notice("move to \(engine.rawValue, privacy: .public): a waiting move was taken back")
            }
            return
        }
        guard !ModelContainerFactory.isRunningInMemory else { throw MoveError.inMemory }
        let context = container.mainContext
        // 1. The backup. Nothing of the person's is at risk in a move (the file stays), but it is the moment a person
        //    would want one, and a failed backup is a reason to stop.
        let backup = try backUp(context)
        moveLog.notice("move to \(engine.rawValue, privacy: .public): backup \(backup?.lastPathComponent ?? "not needed (empty store)", privacy: .public)")
        // 1b. Moving to the engine, that backup is also kept under a name the daily rotation never removes: the
        //     person's tasks as they were on this device before the new sync touched anything. A copy that cannot be
        //     written stops the move, as a failed backup does (round 39, brief 201, from brief 198): the friends are
        //     told it is there. Nothing has changed yet; the daily backup just written stays.
        if engine == .own, let backup, LocalBackup.keepBeforeTheNewSync(backup) == nil {
            moveLog.error("move to the engine: the copy kept before the new sync was not written; nothing moved")
            throw KeptCopyNotWritten()
        }
        // 2. Rows that share an id are left as they are (round 39, brief 201: lose-data finding 1). Merged here they
        //    were merged on the mirror's own context, and the mirror took each deletion to every device still on it:
        //    a phone and a Mac that heard the word in the same minute could each keep the row it listed first and
        //    delete the other, and the task was then gone everywhere. The engine merges them at its first start, with
        //    the mirror off and before its brain reads the store (`SyncEngine.start`): there the row a merge deletes
        //    is no deletion of the item (its id is still here; the start's whole compare forgets that note), and two
        //    devices that kept different rows meet in iCloud as one record (`RecordMerge` M5).
        // 2b. A store moved to the new sync must be whole there before Reset local cache is offered on its in-memory
        //     fallback (`LocalCacheReset.wholeKey`, brief 201's reviews): what it was on an earlier stint says nothing of
        //     now. Forgotten before the preference names the new sync, so a process that ends between the two leaves
        //     no earlier stint's word standing (the second reviewer's second reading).
        if engine == .own { defaults.removeObject(forKey: LocalCacheReset.wholeKey(storeName)) }
        // 3. The preference: from here on the next launch opens the store on `engine`. A move back is the person's
        //    word that this store stays on the mirror: the move made by the app itself never moves it again.
        SyncEngineSwitch.setPreference(engine, storeName: storeName, defaults: defaults)
        if engine == .mirror { defaults.set(true, forKey: SyncEngineAutoMove.stayKey(storeName)) }
        // 3a. The Apple Account the move was written under (round 39, brief 201: lose-data finding 4), as the earlier
        //     sync knows it (`AccountIdentity`'s one-way key; nil when this launch has not identified it yet): a
        //     change of account while the move still waits in this process takes it back (`SyncEngineMoveFinish
        //     .checkAccount`). Only a process that was not left: leaving it finishes the move; a change made while the
        //     app is closed is not seen.
        SyncEngineMoveFinish.rememberAccount(engine == .own ? account() : nil, storeName: storeName, defaults: defaults)
        // 3b. A move that takes a fresh copy (the hand move back, for every device but the first): the store is set
        //     aside at that launch (as Reset local cache does, never deleted), and the mirror downloads its zone into
        //     a new one. The move the app makes by itself never takes one: it always merges (round 34).
        if freshCopy {
            LocalCacheReset.request(storeName: storeName, defaults: defaults)
            moveLog.notice("move to \(engine.rawValue, privacy: .public): with a fresh copy; the store is set aside at the next launch")
        }
        guard relaunch else { return }
        #if os(macOS)
        if storeName == ModelContainerFactory.mainStoreName {
            // 4. The running engine stops before the process goes, so the transport's state is written.
            if let running = shared { await running.stop() }
            relaunchMac(defaults: defaults)
            return
        }
        #endif
        // On the iPhone and iPad (and a side store on the Mac) the person reopens the app, perhaps much later: until
        // then this process goes on syncing on the engine it runs, and taking its deletions down. Stopping it here
        // left an app that looked synced and sent nothing for as long as it stayed in the background (147's F5).
        throw MoveError.reopenToFinish(engine)
    }

    #if os(macOS)
    /// A relaunch for a move is under way in this process.
    static var isRelaunching = false

    /// As Reset local cache relaunches: a new instance, which waits for this one to exit before it opens the store
    /// (`SyncRecovery.waitForPreviousInstance`, through the App Group's defaults), then this one quits.
    /// `activates: false` (the move the app finishes by itself, `SyncEngineMoveFinish`): the new instance opens behind
    /// whatever the person is working in.
    static func relaunchMac(defaults: UserDefaults, activates: Bool = true) {
        // Once: a second call (the hand move relaunches, and this instance stops being the active app while the new
        // one comes forward, which `SyncEngineMoveFinish` reads as its quiet moment) would open a second instance.
        guard !isRelaunching else { return }
        isRelaunching = true
        let me = ProcessInfo.processInfo.processIdentifier
        defaults.set(Int(me), forKey: SyncRecovery.pidKey)
        defaults.set(Date(), forKey: SyncRecovery.atKey)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = activates
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error { moveLog.error("move: relaunch failed: \(error.localizedDescription, privacy: .public)") }
        }
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        Task { @MainActor in
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                if others.contains(where: { $0.processIdentifier != me && !$0.isTerminated }) {
                    NSApplication.shared.terminate(nil)
                    return
                }
            }
            defaults.removeObject(forKey: SyncRecovery.pidKey)
            defaults.removeObject(forKey: SyncRecovery.atKey)
            isRelaunching = false
            moveLog.error("move: no new instance appeared; the move finishes at the next launch")
        }
    }
    #endif
}
