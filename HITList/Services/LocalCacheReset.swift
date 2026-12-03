import Foundation
import OSLog
import HITListCore
#if os(macOS)
import AppKit
#endif

/// Settings → iCloud & data (the Mac: Settings → iCloud) → "Reset local cache…". Only sets a flag: the store can't
/// be moved while this process has it open, so `ModelContainerFactory.make()` moves it on the next launch.
enum LocalCacheReset {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    /// Only offered while iCloud has the data and this device syncs with it: signed out, or with no sync on this store,
    /// nothing could be downloaded into a fresh copy.
    /// Also offered when the store couldn't be opened at all (`isRunningInMemory`), the only way back from inside the
    /// app there: on the earlier sync always, and on the new sync where iCloud held this store whole when the new sync
    /// last said (`wasWholeInICloud`; brief 201's reviews), since the engine never runs on that fallback to say it.
    /// On HITList's own engine (brief 143) it is offered as on the mirror: the store moves aside the same way, the new
    /// file has a new identity, so the engine's ledger (bound to the old file, `SyncLedgerStore.bind(toStore:)`) is
    /// forgotten with it and the engine fetches everything again into the empty store.
    ///
    /// **Never while a move between the engines waits for the next launch** (round 34, brief 172): that launch opens
    /// on the other engine, and a reset beside it would set the store aside there. On the first device of an account
    /// to move, the engine would then start empty against a zone that is still empty, with every task in a store
    /// set aside. The app finishes a waiting move by itself within moments (`SyncEngineMoveFinish`), and the reset
    /// is offered again on the engine, where iCloud holds what it downloads.
    ///
    /// **Never while iCloud does not hold this device's changes** (round 39, brief 201; lose-data finding 2 and the
    /// stranger's finding 5): the question says "Your tasks stay in iCloud", and after the reset the device downloads
    /// only what iCloud holds. On the new sync that is known exactly: offered once the first whole fetch is done,
    /// nothing waits to go, nothing was refused, nothing went wrong and nothing holds (`iCloudHoldsEverything`). Right
    /// after the move, on the first device of an account, none of that is true yet, and a reset would have emptied
    /// the device. On the earlier sync it is not known exactly; what is known is a pause (`SyncState.error`, "Sync
    /// paused: iCloud storage is full"), when nothing of this device's reaches iCloud: not offered then either.
    @MainActor
    static var isAvailable: Bool { blocker == nil }

    /// Why the row is off now, or nil when it is offered: the live read, each input taken from this launch.
    @MainActor
    static var blocker: Blocker? {
        blocker(current: SyncEngineSwitch.current, board: .shared, cloudKitEnabled: ModelContainerFactory.isCloudKitEnabled,
                inMemory: ModelContainerFactory.isRunningInMemory,
                signedIn: CloudSyncMonitor.shared.accountStatus == .available,
                moveWaiting: SyncEngineMoveFinish.isWaiting(), mirrorState: CloudSyncMonitor.shared.rawState,
                wasWholeInICloud: wasWholeInICloud())
    }

    /// The live read with its inputs as arguments, so that a hosted test drives it as a launch does (brief 201's first
    /// review, finding 7: with `onEngine` answered wrongly in the live read every test of the rule stayed green, and
    /// the row would have been offered on a just-moved first device). `current`: the engine this launch runs
    /// (`SyncEngineSwitch.current`); `board`: where the new sync's status is published; `mirrorState`: the earlier
    /// sync's raw state (`CloudSyncMonitor.rawState`), whose error reads "Sync paused: …".
    @MainActor
    static func blocker(current: SyncEngineBoard.Engine, board: SyncEngineBoard, cloudKitEnabled: Bool, inMemory: Bool,
                        signedIn: Bool, moveWaiting: Bool, mirrorState: SyncState, wasWholeInICloud: Bool = false) -> Blocker? {
        let onEngine = current == .own
        let mirrorPaused: Bool = { if case .error = mirrorState { true } else { false } }()
        return blocker(syncRuns: cloudKitEnabled || (onEngine && !inMemory), inMemory: inMemory, signedIn: signedIn,
                       moveWaiting: moveWaiting, onEngine: onEngine, engine: board.status, mirrorPaused: mirrorPaused,
                       wasWholeInICloud: wasWholeInICloud)
    }

    static func isAvailable(syncRuns: Bool, inMemory: Bool, signedIn: Bool, moveWaiting: Bool,
                            onEngine: Bool = false, engine: SyncStatus? = nil, mirrorPaused: Bool = false,
                            wasWholeInICloud: Bool = false) -> Bool {
        blocker(syncRuns: syncRuns, inMemory: inMemory, signedIn: signedIn, moveWaiting: moveWaiting, onEngine: onEngine,
                engine: engine, mirrorPaused: mirrorPaused, wasWholeInICloud: wasWholeInICloud) == nil
    }

    /// Why the row is off. The first two are as before (the row shows its usual words); the others say why
    /// (`ResetLocalCacheGroup.subtitle(for:)`), each only what is known.
    enum Blocker: Equatable {
        /// No sync runs on this store (iCloud off for HITList, a Debug side store with sync off), or signed out:
        /// nothing could be downloaded into a fresh copy (the store here may still be in iCloud, unreached).
        case nothingInICloud
        /// A move between the engines waits for the next launch (round 34, brief 172).
        case moveWaiting
        /// Sync is paused (the earlier sync's error, the new sync's hold or trouble): what reaches iCloud now is not
        /// known, so nothing is set aside for it.
        case paused
        /// The new sync has not yet sent all of this device's changes, or not yet fetched once: busy, not paused.
        case notYetInICloud
        /// A store on the new sync that could not be opened (the in-memory fallback), of which nothing says that iCloud
        /// ever held it whole: the reset would set it aside and download what may be nothing.
        case notKnownInICloud
    }

    /// Pure, for the tests. `onEngine`: this store syncs on the new sync (also on its in-memory fallback, where the
    /// engine never runs and its board says so: off). `engine`: the new sync's status. `mirrorPaused`: on the earlier
    /// sync, its state is an error ("Sync paused: …").
    static func blocker(syncRuns: Bool, inMemory: Bool, signedIn: Bool, moveWaiting: Bool,
                        onEngine: Bool, engine: SyncStatus?, mirrorPaused: Bool, wasWholeInICloud: Bool = false) -> Blocker? {
        guard (syncRuns || inMemory) && signedIn else { return .nothingInICloud }
        if moveWaiting { return .moveWaiting }
        guard onEngine else { return mirrorPaused && !inMemory ? .paused : nil }
        // The in-memory fallback of a store on the new sync (its file would not open): the engine never runs there, so
        // nothing says now what iCloud holds. Offered where iCloud held this store whole when the new sync last said,
        // on the last launch that opened it (brief 201's reviews): before round 39 the row was the only way back from a
        // store that would not open, and on a Mac nothing else in the app mends one. What is left: a change made in the
        // moments before the new sync counts it (the first seconds of a launch, the instant before the process ends).
        if inMemory { return wasWholeInICloud ? nil : .notKnownInICloud }
        guard let engine else { return .notYetInICloud }
        if engine.hold != nil || engine.lastError != nil { return .paused }
        return iCloudHoldsEverything(engine) ? nil : .notYetInICloud
    }

    // MARK: - Whole in iCloud when the new sync last said (for the in-memory fallback)

    /// Whether iCloud holds everything this store has, as the new sync said last on a launch that opened the store
    /// (`watchWhole`): written on each change of `iCloudHoldsEverything`, so a change waiting to go, a refusal, an error
    /// or a hold (HITList's data removed in iCloud, a lost zone, another account, a full iCloud) clears it, and
    /// everything sent sets it again (brief 201's second readings: it said "whole once", and weeks later a store with
    /// changes waiting was offered a reset that left them behind). Forgotten when a move to the new sync is written
    /// (`SyncEngine.move`), so a store just moved must be whole again first.
    static func wholeKey(_ store: String) -> String { "syncEngine.reset.wasWhole.\(store)" }

    /// Whether iCloud held this store whole when the new sync last said (`wholeKey`). Only the new sync's own word on
    /// this store's own launches vouches: the check after an earlier move (`SyncEngineMoveCheck.sameKey`) says nothing
    /// of a later stint, so it is not read (brief 201's second readings).
    @MainActor
    static func wasWholeInICloud(store: String = ModelContainerFactory.storeName,
                                 defaults: UserDefaults = AppGroup.defaults) -> Bool {
        defaults.bool(forKey: wholeKey(store))
    }

    /// Writes `wholeKey` to what `status` says of iCloud now, when that differs from what the key holds. A status that
    /// says nothing yet of iCloud (none, off, starting) leaves the key as the launch before left it. Returns whether it
    /// wrote.
    @discardableResult
    static func noteIfWhole(_ status: SyncStatus?, store: String, defaults: UserDefaults) -> Bool {
        guard let status else { return false }
        switch status.state {
        case .off, .starting: return false
        case .idle, .fetching, .sending, .held: break
        }
        let whole = iCloudHoldsEverything(status)
        guard whole != defaults.bool(forKey: wholeKey(store)) else { return false }
        if whole { defaults.set(true, forKey: wholeKey(store)) } else { defaults.removeObject(forKey: wholeKey(store)) }
        return true
    }

    @MainActor private static var wholeObserver: NSObjectProtocol?

    /// On a launch on the new sync that opened its store (`SyncEngineMoveFinish.install`): the board's status now, then
    /// each it publishes, for the whole launch. Never on the in-memory fallback, where the engine's failed status
    /// would clear the key just before the person needs it.
    @MainActor
    static func watchWhole(board: SyncEngineBoard = .shared, center: NotificationCenter = .default,
                           store: String = ModelContainerFactory.storeName, defaults: UserDefaults = AppGroup.defaults) {
        guard wholeObserver == nil else { return }
        noteIfWhole(board.status, store: store, defaults: defaults)
        wholeObserver = center.addObserver(forName: SyncEngineBoard.statusChanged, object: board, queue: .main) { _ in
            MainActor.assumeIsolated { _ = noteIfWhole(board.status, store: store, defaults: defaults) }
        }
    }

    /// The tests' way to end the watch (a launch keeps it until the process ends).
    @MainActor
    static func stopWatchingWhole(center: NotificationCenter = .default) {
        guard let observer = wholeObserver else { return }
        center.removeObserver(observer)
        wholeObserver = nil
    }

    /// The new sync's own account of it: running (not starting, off or held), its first whole fetch done, nothing
    /// waiting to go, nothing refused for good, no error. Everything this device holds is then in iCloud.
    static func iCloudHoldsEverything(_ status: SyncStatus) -> Bool {
        guard status.firstFetchDone, status.waiting == 0, status.refused.isEmpty, status.lastError == nil else { return false }
        switch status.state {
        case .idle, .fetching, .sending: return true
        case .off, .starting, .held: return false
        }
    }

    /// Asks for a reset of the store this launch opened (`storeName`), by name: another build on the
    /// device that opens a different store (TestFlight's HITList.store, a Development build's own) leaves
    /// the request alone, so a reset never lands on the wrong store.
    static func request(storeName: String = ModelContainerFactory.storeName, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(storeName, forKey: ModelContainerFactory.resetLocalStoreKey)
        log.notice("Reset local store requested for \(storeName, privacy: .public); it runs on the next launch that opens it")
    }

    #if os(macOS)
    /// Relaunch approach: open a second instance of this bundle, and quit as soon as it is running.
    /// The new instance waits in `ModelContainerFactory.make()` until this one has exited before it
    /// moves the store. Quitting can't wait for `openApplication`'s completion: that fires only once
    /// the new instance has finished launching, which it doesn't while it waits for this one.
    /// Calls `failed` when no new instance appears within 10 s, so the caller can ask the user to quit
    /// and reopen instead (the flag stays set, so that finishes the reset too).
    @MainActor
    static func relaunch(failed: @escaping @MainActor () -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error { log.error("Relaunch failed: \(error.localizedDescription, privacy: .public)") }
        }
        let me = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        Task { @MainActor in
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                if others.contains(where: { $0.processIdentifier != me && !$0.isTerminated }) {
                    log.notice("Relaunched for reset; quitting this instance")
                    NSApplication.shared.terminate(nil)
                    return
                }
            }
            log.error("Relaunch for reset: no new instance appeared")
            failed()
        }
    }
    #endif
}
