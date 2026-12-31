import XCTest
import CloudKit
import SwiftData
import SwiftUI
import HITListCore
@testable import HITList

/// Round 34: a move that is written is finished by the app itself at the first quiet moment
/// (`SyncEngineMoveFinish`), and the backup made before a move to the new sync is kept beside the daily ones.
@MainActor
final class SyncEngineMoveFinishTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private let store = "HITList-t34.store"

    override func setUp() async throws {
        suite = "SyncEngineMoveFinishTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        SyncEngineMoveFinish.finishForTesting = nil
    }

    /// A move waits when the store's preference names the other engine, and never when an argument chose this launch's.
    func testAMoveWaitsWhenThePreferenceNamesTheOtherEngine() {
        XCTAssertFalse(SyncEngineMoveFinish.isWaiting(storeName: store, defaults: defaults, current: .mirror, byArgument: false))
        SyncEngineSwitch.setPreference(.own, storeName: store, defaults: defaults)
        XCTAssertTrue(SyncEngineMoveFinish.isWaiting(storeName: store, defaults: defaults, current: .mirror, byArgument: false))
        XCTAssertFalse(SyncEngineMoveFinish.isWaiting(storeName: store, defaults: defaults, current: .own, byArgument: false),
                       "already there")
        XCTAssertFalse(SyncEngineMoveFinish.isWaiting(storeName: store, defaults: defaults, current: .mirror, byArgument: true),
                       "a Debug argument chose the engine: nothing waits")
        SyncEngineSwitch.setPreference(.mirror, storeName: store, defaults: defaults)
        XCTAssertTrue(SyncEngineMoveFinish.isWaiting(storeName: store, defaults: defaults, current: .own, byArgument: false),
                      "the way back waits the same way")
    }

    /// The app ends or relaunches itself only with a move waiting, on the store's own file, when nobody is looking,
    /// and never under a card someone has open.
    func testItFinishesOnlyWhenNobodyIsLookingAndNoCardIsOpen() {
        XCTAssertTrue(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true, cardOpen: false))
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: false, inMemory: false, quiet: true, cardOpen: false))
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: true, quiet: true, cardOpen: false))
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: false, cardOpen: false),
                       "not while the app is in front")
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true, cardOpen: true),
                       "not under something a person is typing in")
    }

    /// A start made for a move that still finds the move waiting makes no other: the app never ends itself in a loop.
    /// Brief 172's findings 6 and 7: never under a sheet, an alert or a panel (typed text would go with the
    /// process), and on an iPhone never in a process the person has not had in front of them (one the system
    /// started in the background for a widget's button or a push is doing that work).
    func testItNeverFinishesUnderSomethingPresentedNorInAProcessNobodyOpened() {
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true, cardOpen: false,
                                                      presented: true, wasActive: true))
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true, cardOpen: false,
                                                      presented: false, wasActive: false))
        XCTAssertTrue(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true, cardOpen: false,
                                                     presented: false, wasActive: true))
        #if os(macOS)
        // A sheet that a test before this one left on a window of its own is none of the app's (2026-12-31, on a busy Mac).
        for window in NSApplication.shared.windows { window.sheets.forEach(window.endSheet) }
        #endif
        // Under hosted tests nothing is presented over the host app's window.
        XCTAssertFalse(SyncEngineMoveFinish.isSomethingPresented)
        // A tip's popover is presented as a sheet is, and is nothing a person types in: seen on George's phone,
        // where it kept a move from finishing (the class's name as iOS 26 and 27 have it).
        XCTAssertTrue(SyncEngineMoveFinish.isOnlyATip(className: "TipUIPopoverViewController"))
        XCTAssertFalse(SyncEngineMoveFinish.isOnlyATip(className: "PresentationHostingController<AnyView>"))
        XCTAssertFalse(SyncEngineMoveFinish.isOnlyATip(className: "UIAlertController"))
    }

    /// Brief 172's finding 2: Reset local cache is not offered while a move waits. The next launch opens on the
    /// other engine, and on the first device of an account the reset would set every task aside there with nothing
    /// in iCloud to download.
    func testResetLocalCacheIsNotOfferedWhileAMoveWaits() {
        XCTAssertTrue(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false))
        XCTAssertFalse(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: true))
        XCTAssertFalse(LocalCacheReset.isAvailable(syncRuns: false, inMemory: true, signedIn: true, moveWaiting: true))
        XCTAssertFalse(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: false, moveWaiting: false))
        XCTAssertTrue(LocalCacheReset.isAvailable(syncRuns: false, inMemory: true, signedIn: true, moveWaiting: false))
        XCTAssertFalse(LocalCacheReset.isAvailable(syncRuns: false, inMemory: false, signedIn: true, moveWaiting: false))
    }

    /// Round 39, brief 201 (lose-data 2; the stranger's finding 5): Reset local cache is offered only while iCloud
    /// holds this device's changes. Its question says "Your tasks stay in iCloud", and after it the device downloads
    /// only what iCloud holds: right after the move, on the first device of an account, iCloud holds nothing yet. On
    /// the new sync that is known exactly; on the earlier sync, a pause ("Sync paused: iCloud storage is full").
    func testResetLocalCacheIsOfferedOnlyWhileICloudHoldsThisDevicesChanges() {
        func blocker(_ status: SyncStatus?) -> LocalCacheReset.Blocker? {
            LocalCacheReset.blocker(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false, onEngine: true,
                                    engine: status, mirrorPaused: false)
        }
        let key = SyncSchema.key(SyncSchema.taskItem, id: UUID())
        // The new sync, the first device of an account, the moment after the move.
        XCTAssertEqual(blocker(nil), .notYetInICloud, "the engine has not said anything yet")
        XCTAssertEqual(blocker(SyncStatus(state: .starting, firstFetchDone: true)), .notYetInICloud, "its launch's compare not made")
        XCTAssertEqual(blocker(SyncStatus(state: .fetching)), .notYetInICloud, "before its first whole fetch")
        XCTAssertEqual(blocker(SyncStatus(state: .idle)), .notYetInICloud, "offline before its first whole fetch")
        XCTAssertEqual(blocker(SyncStatus(state: .sending, waiting: 412, firstFetchDone: true)), .notYetInICloud,
                       "the first send under way")
        XCTAssertEqual(blocker(SyncStatus(state: .idle, firstFetchDone: true, refused: [key])), .notYetInICloud,
                       "iCloud refused one for good")
        XCTAssertEqual(blocker(SyncStatus(state: .held(.storageFull), waiting: 412, firstFetchDone: true)), .paused)
        XCTAssertEqual(blocker(SyncStatus(state: .held(.iCloudNotReady), firstFetchDone: true)), .paused)
        XCTAssertEqual(blocker(SyncStatus(state: .held(.duplicates([key])), firstFetchDone: true)), .paused)
        XCTAssertEqual(blocker(SyncStatus(state: .held(.failed("x")))), .paused,
                       "a failure on a store that opened (its sync records not read): held, nobody knows")
        XCTAssertEqual(blocker(SyncStatus(state: .idle, waiting: 3, firstFetchDone: true, lastError: "offline")), .paused)
        // Everything in iCloud: offered, also while the engine fetches or sends with nothing of its own waiting.
        XCTAssertNil(blocker(SyncStatus(state: .idle, firstFetchDone: true)))
        XCTAssertNil(blocker(SyncStatus(state: .fetching, firstFetchDone: true)))
        XCTAssertNil(blocker(SyncStatus(state: .sending, firstFetchDone: true)))
        XCTAssertTrue(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false,
                                                  onEngine: true, engine: SyncStatus(state: .idle, firstFetchDone: true)))
        XCTAssertFalse(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false,
                                                   onEngine: true, engine: SyncStatus(state: .sending, waiting: 1, firstFetchDone: true)))
        // The earlier sync: off while paused; its in-memory fallback keeps its way back.
        XCTAssertFalse(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false,
                                                   mirrorPaused: true))
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false,
                                               onEngine: false, engine: nil, mirrorPaused: true), .paused)
        XCTAssertTrue(LocalCacheReset.isAvailable(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false,
                                                  mirrorPaused: false))
        XCTAssertTrue(LocalCacheReset.isAvailable(syncRuns: false, inMemory: true, signedIn: true, moveWaiting: false,
                                                  mirrorPaused: true))
        // What came before still comes first, with the row's usual words.
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: true, inMemory: false, signedIn: false, moveWaiting: false,
                                               onEngine: true, engine: nil, mirrorPaused: true), .nothingInICloud)
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: true,
                                               onEngine: false, engine: nil, mirrorPaused: true), .moveWaiting)
        // The words under the row.
        // Brief 201's second review: only what is known (was "…: your changes here aren't in iCloud yet.").
        XCTAssertEqual(ResetLocalCacheGroup.subtitle(for: .paused), "Not while sync is paused.")
        XCTAssertEqual(ResetLocalCacheGroup.subtitle(for: .notYetInICloud), "Not until your changes here are in iCloud.")
        for blocker in [LocalCacheReset.Blocker.nothingInICloud, .moveWaiting] {
            XCTAssertEqual(ResetLocalCacheGroup.subtitle(for: blocker), ResetLocalCacheGroup.subtitle)
        }
        XCTAssertEqual(ResetLocalCacheGroup.subtitle(for: nil), "Downloads it all again; changes that haven't synced yet won't come back",
                       "what a person can count on (brief 201's second review: the backup is best effort)")
        for words in [ResetLocalCacheGroup.subtitle, ResetLocalCacheGroup.pausedSubtitle, ResetLocalCacheGroup.notYetSubtitle] {
            for word in ["CloudKit", "engine", "zone", "mirror", "lost"] {
                XCTAssertFalse(words.localizedCaseInsensitiveContains(word), "\(words): \(word)")
            }
        }
    }

    /// Brief 201's first review (finding 2): a store on the new sync that cannot be opened (the in-memory fallback) can
    /// be reset again where iCloud held it whole when the new sync last said, on a launch that opened it (brief 201's
    /// second readings: not "once", and not the check after an earlier move). A just-moved first device that was never
    /// whole sees the row off, with what to do instead. The rule is asked again when the question is answered.
    func testResetIsOfferedAgainOnTheFallbackWhereICloudHeldTheStoreWhole() async throws {
        let failed = SyncStatus(state: .held(.failed("HITList couldn't open the data on this device.")))
        func fallback(whole: Bool) -> LocalCacheReset.Blocker? {
            LocalCacheReset.blocker(syncRuns: false, inMemory: true, signedIn: true, moveWaiting: false, onEngine: true,
                                    engine: failed, mirrorPaused: false, wasWholeInICloud: whole)
        }
        XCTAssertEqual(fallback(whole: false), .notKnownInICloud, "never known whole: off, and says why")
        XCTAssertNil(fallback(whole: true), "known whole once: the way back from a store that won't open")
        let board = SyncEngineBoard()
        board.launched(.own, actions: nil)
        board.publish(failed)
        for whole in [false, true] {
            XCTAssertEqual(LocalCacheReset.blocker(current: .own, board: board, cloudKitEnabled: false, inMemory: true,
                                                   signedIn: true, moveWaiting: false, mirrorState: .localOnly("x"),
                                                   wasWholeInICloud: whole), whole ? nil : .notKnownInICloud)
        }
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: true, inMemory: false, signedIn: true, moveWaiting: false,
                                               onEngine: true, engine: failed, mirrorPaused: false, wasWholeInICloud: true),
                       .paused, "a store that opened: what was once whole says nothing of now")
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: false, inMemory: true, signedIn: false, moveWaiting: false,
                                               onEngine: true, engine: failed, mirrorPaused: false, wasWholeInICloud: true),
                       .nothingInICloud, "signed out: never")
        XCTAssertEqual(ResetLocalCacheGroup.subtitle(for: .notKnownInICloud),
                       "Not while this device's tasks can't be opened: quit HITList and open it again. If this keeps happening, send the sync log.")
        XCTAssertEqual(ResetLocalCacheGroup.notResetWords(.notKnownInICloud), ResetLocalCacheGroup.notKnownSubtitle)
        XCTAssertEqual(ResetLocalCacheGroup.notResetWords(.paused), ResetLocalCacheGroup.pausedSubtitle)
        // Signed out, or no sync on this store: only that nothing can be downloaded now is known (brief 201, round 2b: a
        // device signed out on the new sync still has its tasks in iCloud, so "the only copy" was untrue).
        XCTAssertEqual(ResetLocalCacheGroup.notResetWords(.nothingInICloud),
                       "Not while this device isn't syncing with iCloud: nothing could be downloaded into a fresh copy.")
        XCTAssertFalse(ResetLocalCacheGroup.notResetWords(.nothingInICloud).contains("only copy"))
        for blocker in [LocalCacheReset.Blocker.nothingInICloud, .moveWaiting, .notKnownInICloud, .paused, .notYetInICloud] {
            let words = ResetLocalCacheGroup.notResetWords(blocker)
            XCTAssertFalse(words.isEmpty)
            for word in ["CloudKit", "engine", "zone", "mirror"] { XCTAssertFalse(words.localizedCaseInsensitiveContains(word), words) }
        }

        // What the new sync says of iCloud now (brief 201's second readings): written on each change of
        // `iCloudHoldsEverything`, so a change waiting, a refusal, an error or a hold (a purge, a lost zone, an account
        // switch, a full iCloud) clears it; a status that says nothing yet of iCloud (none, off, starting) leaves it as
        // the launch before left it; forgotten when a move is written.
        let whole = SyncStatus(state: .idle, firstFetchDone: true)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults))
        XCTAssertFalse(LocalCacheReset.noteIfWhole(SyncStatus(state: .sending, waiting: 3, firstFetchDone: true), store: store, defaults: defaults))
        XCTAssertFalse(LocalCacheReset.noteIfWhole(SyncStatus(state: .idle), store: store, defaults: defaults), "before its first fetch")
        XCTAssertTrue(LocalCacheReset.noteIfWhole(whole, store: store, defaults: defaults))
        XCTAssertFalse(LocalCacheReset.noteIfWhole(whole, store: store, defaults: defaults), "written only when it changes")
        XCTAssertTrue(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults))
        for quiet in [nil, SyncStatus(state: .off), SyncStatus(state: .starting, waiting: 2)] as [SyncStatus?] {
            XCTAssertFalse(LocalCacheReset.noteIfWhole(quiet, store: store, defaults: defaults), "\(String(describing: quiet))")
        }
        XCTAssertTrue(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults), "kept through a launch's start and end")
        let key = SyncSchema.key(SyncSchema.taskItem, id: UUID())
        for notWhole in [SyncStatus(state: .sending, waiting: 1, firstFetchDone: true),
                         SyncStatus(state: .idle, firstFetchDone: true, refused: [key]),
                         SyncStatus(state: .idle, firstFetchDone: true, lastError: "offline"),
                         SyncStatus(state: .held(.zonePurged), firstFetchDone: true),
                         SyncStatus(state: .held(.storageFull), firstFetchDone: true),
                         SyncStatus(state: .fetching)] { // the last: another account, its first fetch not yet done
            XCTAssertTrue(LocalCacheReset.noteIfWhole(notWhole, store: store, defaults: defaults), "\(notWhole)")
            XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults), "\(notWhole): not whole now")
            XCTAssertTrue(LocalCacheReset.noteIfWhole(whole, store: store, defaults: defaults), "and whole again")
        }
        try await SyncEngine.move(to: .own, container: ModelContainerFactory.preview(), storeName: store, defaults: defaults,
                                  current: .mirror, backUp: { _ in nil }, relaunch: false)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults), "a store just moved must be whole again")
        defaults.set(true, forKey: SyncEngineMoveCheck.sameKey(store))
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults),
                       "the check after an earlier move vouches for nothing now: only the new sync's own word")
        defaults.removeObject(forKey: SyncEngineMoveCheck.sameKey(store))

        // The watch on a launch that opened the store follows the board's statuses for the whole launch.
        let watched = SyncEngineBoard()
        LocalCacheReset.watchWhole(board: watched, center: .default, store: store, defaults: defaults)
        defer { LocalCacheReset.stopWatchingWhole(center: .default) }
        func settles(_ expected: Bool) async throws {
            for _ in 0..<50 where LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults) != expected {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        watched.publish(SyncStatus(state: .sending, waiting: 1, firstFetchDone: true))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults))
        watched.publish(whole)
        try await settles(true)
        XCTAssertTrue(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults))
        watched.publish(SyncStatus(state: .sending, waiting: 2, firstFetchDone: true))
        try await settles(false)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults), "two changes made later in the launch")
        watched.publish(whole)
        try await settles(true)
        XCTAssertTrue(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults), "sent: whole again")

        // A launch on the new sync that opened its store arms the watch (as it arms the account's on the earlier sync):
        // on the fallback the failed status would clear the key just before the person needs it. The reset asks the
        // rule again when its question is answered. `install` does not run under hosted tests: the sources say it.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let finish = try? String(contentsOf: root.appending(path: "HITList/Services/SyncEngine/SyncEngineMoveFinish.swift"), encoding: .utf8),
              let row = try? String(contentsOf: root.appending(path: "HITList/Views/Settings/ICloudSettingsGroups.swift"), encoding: .utf8)
        else { throw XCTSkip("the sources are out of reach") }
        XCTAssertTrue(finish.contains("if SyncEngineSwitch.current == .mirror { watchAccount() }"))
        XCTAssertTrue(finish.contains("if SyncEngineSwitch.current == .own, !ModelContainerFactory.isRunningInMemory { LocalCacheReset.watchWhole() }"))
        let asked = try XCTUnwrap(row.range(of: "if let blocker = LocalCacheReset.blocker {"))
        let requested = try XCTUnwrap(row.range(of: "LocalCacheReset.request()"))
        XCTAssertLessThan(asked.lowerBound, requested.lowerBound, "asked again before the reset is requested")
    }

    // MARK: - Brief 201, round 2 (the first reviewer's second reading): what the key says when iCloud no longer holds
    // everything

    /// Whole once, then three changes made offline that never reached iCloud, then the file will not open: the
    /// fallback offered Reset, and the three were in no fresh copy (only the store set aside for 30 days). The
    /// reviewer's test, taken as written.
    func testREV201_aStoreWholeOnceThenWaitingIsNotWholeOnItsFallback() {
        XCTAssertTrue(LocalCacheReset.noteIfWhole(SyncStatus(state: .idle, firstFetchDone: true), store: store, defaults: defaults))
        LocalCacheReset.noteIfWhole(SyncStatus(state: .idle, waiting: 3, firstFetchDone: true, lastError: "offline"),
                                    store: store, defaults: defaults)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults),
                       "three changes wait to go: iCloud does not hold this store whole now")
        XCTAssertEqual(LocalCacheReset.blocker(syncRuns: false, inMemory: true, signedIn: true, moveWaiting: false,
                                               onEngine: true, engine: SyncStatus(state: .held(.failed("x"))), mirrorPaused: false,
                                               wasWholeInICloud: LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults)),
                       .notKnownInICloud)
    }

    /// The check after an earlier move agreed (`SyncEngineMoveCheck.sameKey`); the store went back to the earlier sync
    /// and was moved again. What the last stint's check found says nothing of now. The reviewer's test, as written.
    func testREV201_aSecondMoveForgetsTheEarlierChecksAgreementToo() async throws {
        defaults.set(true, forKey: SyncEngineMoveCheck.sameKey(store))
        try await SyncEngine.move(to: .own, container: ModelContainerFactory.preview(), storeName: store, defaults: defaults,
                                  current: .mirror, backUp: { _ in nil }, relaunch: false)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: defaults),
                       "a store just moved must be whole again: what the last stint's check found says nothing of now")
    }

    /// Defaults that note each key written or removed, in order.
    private final class RecordingDefaults: UserDefaults, @unchecked Sendable {
        var writes: [String] = []
        override func set(_ value: Any?, forKey defaultName: String) {
            writes.append(defaultName)
            super.set(value, forKey: defaultName)
        }
        override func removeObject(forKey defaultName: String) {
            writes.append("-" + defaultName)
            super.removeObject(forKey: defaultName)
        }
    }

    /// Brief 201, round 2b (the second reviewer's finding 3): a move to the new sync forgets the key before it writes
    /// the preference. Forgotten after, a process that ended between the two left an earlier stint's key standing for
    /// a store the next launch opens on the new sync.
    func testAMoveForgetsTheKeyBeforeItNamesTheNewSync() async throws {
        let recording = try XCTUnwrap(RecordingDefaults(suiteName: suite))
        recording.set(true, forKey: LocalCacheReset.wholeKey(store))
        recording.writes = []
        try await SyncEngine.move(to: .own, container: ModelContainerFactory.preview(), storeName: store, defaults: recording,
                                  current: .mirror, backUp: { _ in nil }, relaunch: false)
        XCTAssertFalse(LocalCacheReset.wasWholeInICloud(store: store, defaults: recording))
        let forgot = try XCTUnwrap(recording.writes.firstIndex(of: "-" + LocalCacheReset.wholeKey(store)), "\(recording.writes)")
        let named = try XCTUnwrap(recording.writes.firstIndex(of: SyncEngineSwitch.preferenceKey(storeName: store)),
                                  "\(recording.writes)")
        XCTAssertLessThan(forgot, named, "the key goes before the preference names the new sync: \(recording.writes)")
    }

    /// Brief 201's second review (finding 2): the Reset row's words are true in every state it can be shown in. A pause
    /// may have nothing waiting (offline with everything sent) or be a build that needs an update: "your changes here
    /// aren't in iCloud yet" is not known there. The backup before a reset is best effort, and on a store that would
    /// not open it holds nothing: the usual words promise no backup.
    func testTheResetRowsWordsAreTrueInEveryState() {
        XCTAssertEqual(ResetLocalCacheGroup.pausedSubtitle, "Not while sync is paused.")
        XCTAssertEqual(ResetLocalCacheGroup.subtitle, "Downloads it all again; changes that haven't synced yet won't come back")
        for words in [ResetLocalCacheGroup.subtitle, ResetLocalCacheGroup.pausedSubtitle, ResetLocalCacheGroup.notYetSubtitle,
                      ResetLocalCacheGroup.notKnownSubtitle] {
            XCTAssertFalse(words.localizedCaseInsensitiveContains("backup"), words)
            XCTAssertFalse(words.localizedCaseInsensitiveContains("aren't in iCloud yet"), words)
        }
        XCTAssertFalse(ResetLocalCacheGroup.question.contains("are only in that backup"), "the backup is best effort")
        XCTAssertTrue(ResetLocalCacheGroup.question.contains("tries to save a backup"))
        // Brief 201, round 2b (the second reviewer's finding 3): on a store that cannot be opened the backup would be of
        // an empty store, so the question there promises none and says what is so. Neither question promises that every
        // change is in iCloud (round 2: a change made in the moments before the new sync counts it may not be).
        let fallback = ResetLocalCacheGroup.question(inMemory: true)
        XCTAssertEqual(fallback, "This device's copy of your tasks can't be opened. HITList sets it aside, keeps it for at "
                       + "least 30 days, and downloads what iCloud holds into a fresh copy. Changes made here that hadn't "
                       + "synced won't be in it.")
        XCTAssertFalse(fallback.localizedCaseInsensitiveContains("backup"), fallback)
        XCTAssertEqual(ModelContainerFactory.trashKeepsFor, 30 * 86_400, "the words name the days the copy is kept")
        XCTAssertEqual(ResetLocalCacheGroup.question(inMemory: false), ResetLocalCacheGroup.question)
        for words in [ResetLocalCacheGroup.question, fallback] {
            XCTAssertTrue(words.contains("synced") && words.contains("won't be in it"), words)
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        if let row = try? String(contentsOf: root.appending(path: "HITList/Views/Settings/ICloudSettingsGroups.swift"), encoding: .utf8) {
            XCTAssertTrue(row.contains("Text(Self.question(inMemory: ModelContainerFactory.isRunningInMemory))"))
        }
    }

    /// Brief 201's second review (finding 4): the take-back forgets the move's date and its account before it sets the
    /// preference back. The seam is the defaults it writes, in their order: each prefix of that sequence is what a
    /// process ended in the middle leaves for its next launch, and none may leave a store on the earlier sync "moved
    /// before" (it would then never move by itself, nor follow its account).
    func testTheTakeBackNeverLeavesAStoreMovedBeforeOnTheEarlierSync() async throws {
        final class Recording: UserDefaults {
            var removed: [String] = []
            override func removeObject(forKey defaultName: String) {
                removed.append(defaultName)
                super.removeObject(forKey: defaultName)
            }
        }
        let name = "TakeBackOrder-\(UUID().uuidString)"
        let recording = try XCTUnwrap(Recording(suiteName: name))
        defer { recording.removePersistentDomain(forName: name) }
        func written(_ defaults: UserDefaults) async throws {
            try await SyncEngine.move(to: .own, container: ModelContainerFactory.preview(), storeName: store, defaults: defaults,
                                      current: .mirror, backUp: { _ in nil }, account: { "acct1:aaaa" }, relaunch: false)
            defaults.set(Date(), forKey: SyncEngineAutoMove.movedAtKey(store)) // as the runner writes after its move
        }
        try await written(recording)
        recording.removed = []
        XCTAssertTrue(SyncEngineMoveFinish.checkAccount(storeName: store, defaults: recording, current: .mirror, byArgument: false,
                                                        account: "acct1:bbbb", status: .available, log: { _ in }))
        let steps = recording.removed
        let preference = try XCTUnwrap(steps.firstIndex(of: SyncEngineSwitch.preferenceKey(storeName: store)), "\(steps)")
        let movedAt = try XCTUnwrap(steps.firstIndex(of: SyncEngineAutoMove.movedAtKey(store)), "\(steps)")
        let account = try XCTUnwrap(steps.firstIndex(of: SyncEngineMoveFinish.accountKey(store)), "\(steps)")
        XCTAssertLessThan(movedAt, preference, "\(steps)")
        XCTAssertLessThan(account, preference, "\(steps)")
        // Every prefix, replayed on a store of its own as the next launch reads it.
        for count in 0...steps.count {
            let prefix = "TakeBackPrefix-\(UUID().uuidString)"
            let state = try XCTUnwrap(UserDefaults(suiteName: prefix))
            defer { state.removePersistentDomain(forName: prefix) }
            try await written(state)
            for key in steps.prefix(count) { state.removeObject(forKey: key) }
            let onTheEarlierSync = SyncEngineSwitch.nextEngine(storeName: store, defaults: state) == .mirror
            XCTAssertFalse(onTheEarlierSync && SyncEngineAutoMove.movedBefore(store: store, defaults: state),
                           "after \(steps.prefix(count)): on the earlier sync and \"moved before\"")
        }
    }

    /// Brief 201's first review (finding 7): the row's live read, driven as a launch drives it. A store on the new sync
    /// (`current: .own`) reads the board's status: off right after the move, during the first send, while held; offered
    /// once iCloud holds everything. On the earlier sync a paused state turns it off. With `onEngine` answered wrongly
    /// in the live read, the just-moved case fails here.
    func testTheResetRowsLiveReadFollowsTheEnginesOwnStatus() {
        let board = SyncEngineBoard()
        func blocker(_ current: SyncEngineBoard.Engine, mirror: SyncState = .synced(Date())) -> LocalCacheReset.Blocker? {
            LocalCacheReset.blocker(current: current, board: board, cloudKitEnabled: current == .mirror, inMemory: false,
                                    signedIn: true, moveWaiting: false, mirrorState: mirror)
        }
        board.launched(.own, actions: nil)
        XCTAssertEqual(blocker(.own), .notYetInICloud, "launched on the new sync, nothing said yet")
        board.publish(SyncStatus(state: .fetching))
        XCTAssertEqual(blocker(.own), .notYetInICloud, "the just-moved first device, before its first whole fetch")
        board.publish(SyncStatus(state: .sending, waiting: 412, firstFetchDone: true))
        XCTAssertEqual(blocker(.own), .notYetInICloud, "its first send under way")
        board.publish(SyncStatus(state: .held(.storageFull), waiting: 412, firstFetchDone: true))
        XCTAssertEqual(blocker(.own), .paused)
        board.publish(SyncStatus(state: .idle, firstFetchDone: true))
        XCTAssertNil(blocker(.own), "iCloud holds everything: offered")
        // The earlier sync: the board has no status; its own state decides.
        let mirrorBoard = SyncEngineBoard()
        mirrorBoard.launched(.mirror, actions: nil)
        XCTAssertNil(LocalCacheReset.blocker(current: .mirror, board: mirrorBoard, cloudKitEnabled: true, inMemory: false,
                                             signedIn: true, moveWaiting: false, mirrorState: .synced(Date())))
        XCTAssertEqual(LocalCacheReset.blocker(current: .mirror, board: mirrorBoard, cloudKitEnabled: true, inMemory: false,
                                               signedIn: true, moveWaiting: false,
                                               mirrorState: .error("iCloud storage is full", Date())), .paused)
        XCTAssertEqual(LocalCacheReset.blocker(current: .mirror, board: mirrorBoard, cloudKitEnabled: false, inMemory: false,
                                               signedIn: true, moveWaiting: false, mirrorState: .localOnly("off")),
                       .nothingInICloud, "no sync on this store")
    }

    /// Brief 201's first review (finding 7; its pin, kept under its name and changed to the live read's new shape): the
    /// launch's own values reach the live read, and the row is off whenever the rule says why.
    func testREV201_theResetRowReadsTheEnginesOwnStatus() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let reset = try? String(contentsOf: root.appending(path: "HITList/Services/LocalCacheReset.swift"), encoding: .utf8),
              let row = try? String(contentsOf: root.appending(path: "HITList/Views/Settings/ICloudSettingsGroups.swift"),
                                    encoding: .utf8) else { throw XCTSkip("the sources are out of reach") }
        XCTAssertTrue(reset.contains("blocker(current: SyncEngineSwitch.current, board: .shared,"),
                      "the live rule is told which sync this launch runs, and reads the board the engine publishes to")
        XCTAssertTrue(reset.contains("mirrorState: CloudSyncMonitor.shared.rawState"), "and the earlier sync's raw state")
        XCTAssertTrue(reset.contains("let onEngine = current == .own"))
        XCTAssertTrue(reset.contains("onEngine: onEngine, engine: board.status"))
        XCTAssertTrue(row.contains("let blocker = LocalCacheReset.blocker") && row.contains(".disabled(blocker != nil)"),
                      "the row is off whenever the rule says why")
    }

    /// Round 39, brief 201 (lose-data 4): a move remembers the Apple Account it was written under, and a change of
    /// account before it finishes (a sign-out, or another account, while the app stayed open on the earlier sync)
    /// takes it back: the earlier sync empties the device or fills it with the other account's tasks, and the first
    /// launch on the new sync must not start the account's new sync with that. Never the person's "stay" key: the app
    /// moves the store again once it has caught up under whichever account is signed in.
    func testAMoveIsTakenBackWhenTheAccountChangesBeforeItFinishes() async throws {
        let container = ModelContainerFactory.preview()
        var lines: [String] = []
        func move(account: String?) async throws {
            try await SyncEngine.move(to: .own, container: container, storeName: store, defaults: defaults, current: .mirror,
                                      backUp: { _ in nil }, account: { account }, relaunch: false)
            defaults.set(Date(), forKey: SyncEngineAutoMove.movedAtKey(store)) // as the runner writes after its move
        }
        func check(_ account: String?, _ status: CKAccountStatus?, current: SyncEngineBoard.Engine = .mirror) -> Bool {
            SyncEngineMoveFinish.checkAccount(storeName: store, defaults: defaults, current: current, byArgument: false,
                                              account: account, status: status, log: { lines.append($0) })
        }
        var next: SyncEngineBoard.Engine { SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults) }

        try await move(account: "acct1:aaaa")
        XCTAssertEqual(defaults.string(forKey: SyncEngineMoveFinish.accountKey(store)), "acct1:aaaa", "the move remembers it")
        // Not known yet, the same account, or a blip: the move stands.
        XCTAssertFalse(check(nil, .available))
        XCTAssertFalse(check("acct1:aaaa", .available))
        XCTAssertFalse(check(nil, .couldNotDetermine))
        XCTAssertFalse(check("acct1:bbbb", .temporarilyUnavailable))
        XCTAssertFalse(check("acct1:bbbb", .available, current: .own), "on the new sync this is not the place")
        XCTAssertEqual(next, .own)
        // Another account: taken back.
        XCTAssertTrue(check("acct1:bbbb", .available))
        XCTAssertEqual(next, .mirror)
        XCTAssertNil(defaults.object(forKey: SyncEngineAutoMove.movedAtKey(store)))
        XCTAssertNil(defaults.string(forKey: SyncEngineMoveFinish.accountKey(store)))
        XCTAssertFalse(defaults.bool(forKey: SyncEngineAutoMove.stayKey(store)), "never the person's stay key")
        XCTAssertFalse(SyncEngineAutoMove.movedBefore(store: store, defaults: defaults), "the app may move it again")
        XCTAssertTrue(lines.last?.contains("another Apple Account signed in") == true, "\(lines)")
        XCTAssertFalse(check("acct1:bbbb", .available), "nothing waits any more")

        // Signed out: taken back too.
        try await move(account: "acct1:aaaa")
        XCTAssertTrue(check(nil, .noAccount))
        XCTAssertEqual(next, .mirror)
        XCTAssertTrue(lines.last?.contains("signed out") == true, "\(lines)")

        // A move whose account was not known (or one written by an earlier build): nothing to compare, nothing done.
        try await move(account: nil)
        XCTAssertNil(defaults.string(forKey: SyncEngineMoveFinish.accountKey(store)))
        XCTAssertFalse(check("acct1:bbbb", .available))
        XCTAssertFalse(check(nil, .noAccount))
        XCTAssertEqual(next, .own)
        // Canceled by the person: the account is forgotten with the move (and their stay key written, as before).
        try await move(account: "acct1:aaaa")
        try await SyncEngine.move(to: .mirror, container: container, storeName: store, defaults: defaults, current: .mirror,
                                  backUp: { _ in nil }, relaunch: false)
        XCTAssertNil(defaults.string(forKey: SyncEngineMoveFinish.accountKey(store)))
        XCTAssertTrue(defaults.bool(forKey: SyncEngineAutoMove.stayKey(store)))

        // The rule alone.
        XCTAssertEqual(SyncEngineMoveFinish.accountVerdict(movedUnder: nil, current: "x", status: .available), .unknown)
        XCTAssertEqual(SyncEngineMoveFinish.accountVerdict(movedUnder: "a", current: nil, status: .available), .unknown)
        XCTAssertEqual(SyncEngineMoveFinish.accountVerdict(movedUnder: "a", current: "a", status: .available), .same)
        XCTAssertEqual(SyncEngineMoveFinish.accountVerdict(movedUnder: "a", current: "b", status: .available), .another)
        XCTAssertEqual(SyncEngineMoveFinish.accountVerdict(movedUnder: "a", current: nil, status: .noAccount), .signedOut)
        XCTAssertEqual(SyncEngineMoveFinish.accountVerdict(movedUnder: "a", current: "b", status: .restricted), .unknown)
    }

    func testAStartThatDidNotFinishTheMoveIsNotMadeAgain() {
        XCTAssertFalse(SyncEngineMoveFinish.givesUp(waiting: true, triedFor: nil, next: .own), "the first time")
        XCTAssertTrue(SyncEngineMoveFinish.givesUp(waiting: true, triedFor: "own", next: .own), "tried, and still waiting")
        XCTAssertFalse(SyncEngineMoveFinish.givesUp(waiting: true, triedFor: "own", next: .mirror), "another move, another try")
        XCTAssertFalse(SyncEngineMoveFinish.givesUp(waiting: false, triedFor: "own", next: .own), "nothing waits")
    }

    /// The Mac relaunches itself only for a store a plain relaunch opens again.
    func testOnlyAStoreARelaunchReopensIsRelaunched() {
        XCTAssertTrue(SyncEngineMoveFinish.reopensByItself(storeName: "HITList.store"))
        XCTAssertTrue(SyncEngineMoveFinish.reopensByItself(storeName: "HITList-Development.store"), "a Development build's own")
        XCTAssertFalse(SyncEngineMoveFinish.reopensByItself(storeName: "HITList-r34a.store"), "named by its launcher's environment")
    }

    /// Under tests nothing was installed, so the launch's hooks do nothing at all.
    func testNothingIsDoneUnderTests() {
        var finished = 0
        SyncEngineMoveFinish.moveWritten()
        SyncEngineMoveFinish.finishIfQuiet()
        XCTAssertEqual(finished, 0)
        SyncEngineMoveFinish.finishForTesting = { finished += 1 }
        SyncEngineMoveFinish.finishIfQuiet()
        XCTAssertEqual(finished, 0, "and with a test watching: no move waits on the tests' own store")
    }

    /// Any window's open card counts.
    func testAnOpenCardInAnyWindowCounts() {
        let a = PopoutController(draftDefaults: defaults), b = PopoutController(draftDefaults: defaults)
        XCTAssertFalse(a.state.isQuickAddOpen || b.state.isQuickAddOpen)
        let before = PopoutController.isAnyCardOpen
        b.openQuickAdd()
        XCTAssertTrue(PopoutController.isAnyCardOpen)
        b.closeAll()
        XCTAssertEqual(PopoutController.isAnyCardOpen, before)
        _ = a
    }

    #if os(macOS)
    /// Round 39, brief 201 (from the update dot's review): on the Mac the finish asks the question Update and Restart
    /// asks, so an inline card a person types in (the Flipboard's switch and Switchboard cards, `.countsAsOpenCard`)
    /// keeps the app from relaunching itself to finish a move, as a popout card does. The move waits; it is never
    /// undone: it finishes at the next quiet moment once the card is closed.
    func testOnTheMacAnInlineCardKeepsTheFinishFromRelaunching() throws {
        OpenInlineCards.reset()
        defer { OpenInlineCards.reset() }
        let popoutsBefore = PopoutController.isAnyCardOpen
        try XCTSkipIf(popoutsBefore, "a card is open in the host app's own window")
        XCTAssertFalse(SyncEngineMoveFinish.isAnyCardOpen)
        let card = UUID()
        OpenInlineCards.set(card, open: true)
        XCTAssertTrue(SyncEngineMoveFinish.isAnyCardOpen, "an inline card counts")
        XCTAssertEqual(SyncEngineMoveFinish.isAnyCardOpen, AppUpdateRules.anyCardOpen, "the same question as the update's")
        XCTAssertFalse(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true,
                                                      cardOpen: SyncEngineMoveFinish.isAnyCardOpen))
        OpenInlineCards.set(card, open: false)
        XCTAssertFalse(SyncEngineMoveFinish.isAnyCardOpen)
        XCTAssertTrue(SyncEngineMoveFinish.mayFinish(waiting: true, inMemory: false, quiet: true,
                                                     cardOpen: SyncEngineMoveFinish.isAnyCardOpen), "closed: it finishes")
        // The finish asks it at both of its places (the rules' tests pass the answer themselves).
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "HITList/Services/SyncEngine/SyncEngineMoveFinish.swift")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else { throw XCTSkip("the sources are out of reach") }
        XCTAssertTrue(text.contains("cardOpen: isAnyCardOpen, presented: isSomethingPresented"))
        XCTAssertTrue(text.contains("isWaiting(), !isAnyCardOpen, !isSomethingPresented"))
        XCTAssertEqual(text.components(separatedBy: "PopoutController.isAnyCardOpen").count - 1, 1,
                       "the popout cards are asked only through isAnyCardOpen")
    }
    #endif

    /// The backup made before a move to the new sync is kept under a name the daily rotation never removes.
    func testTheBackupBeforeTheNewSyncIsKeptThroughTheRotation() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "t34-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let day0 = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try LocalBackup.write(Data("before".utf8), in: folder, now: day0)
        let kept = try XCTUnwrap(LocalBackup.keepBeforeTheNewSync(first))
        XCTAssertTrue(kept.lastPathComponent.hasPrefix("HITList before the new sync "), kept.lastPathComponent)
        XCTAssertFalse(LocalBackup.backups(in: folder).contains(kept), "not one of the daily backups")
        // A second move the same day leaves the kept copy as it is: the later backup was made after the new sync had
        // already had the store (brief 172). It never piles up either.
        let again = try LocalBackup.write(Data("again".utf8), in: folder, now: day0)
        XCTAssertEqual(LocalBackup.keepBeforeTheNewSync(again), kept)
        XCTAssertEqual(String(decoding: try Data(contentsOf: kept), as: UTF8.self), "before")
        XCTAssertEqual(LocalBackup.keptBeforeTheNewSync(in: folder).count, 1)
        // Three weeks of daily backups: the first day's is rotated away, the kept copy is not.
        for day in 1...21 {
            try LocalBackup.write(Data("day \(day)".utf8), in: folder, now: day0.addingTimeInterval(Double(day) * 86_400))
        }
        XCTAssertEqual(LocalBackup.backups(in: folder).count, LocalBackup.keep)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "the daily one is gone")
        XCTAssertEqual(String(decoding: try Data(contentsOf: kept), as: UTF8.self), "before")
    }

    /// The move itself keeps that copy when it goes to the engine, and not on the way back.
    func testTheMoveToTheEngineKeepsItsBackup() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "t34-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let container = ModelContainerFactory.preview()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try await SyncEngine.move(to: .own, container: container, storeName: store, defaults: defaults, current: .mirror,
                                  backUp: { _ in try LocalBackup.write(Data("{}".utf8), in: folder, now: now) }, relaunch: false)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names.count, 2, "\(names)")
        XCTAssertTrue(names.contains { $0.hasPrefix("HITList before the new sync ") }, "\(names)")
        try await SyncEngine.move(to: .mirror, container: container, storeName: store, defaults: defaults, current: .own,
                                  backUp: { _ in try LocalBackup.write(Data("{}".utf8), in: folder, now: now.addingTimeInterval(86_400)) },
                                  relaunch: false)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 3, "the way back keeps no second copy")
    }

    /// Round 39, brief 201 (from brief 198): a copy kept before the new sync that cannot be written stops the move, as
    /// a failed backup does. Nothing is moved (no preference, no account remembered, no stay key); the app's own move
    /// logs that it didn't happen and tries again at its next launch; the hand move says "Nothing moved: …".
    func testAMoveWhoseKeptCopyCannotBeWrittenMovesNothing() async throws {
        let container = ModelContainerFactory.preview()
        // A backup whose folder is gone by the time the copy is made: the copy cannot be written.
        let nowhere = FileManager.default.temporaryDirectory.appending(path: "t201-gone-\(UUID().uuidString)")
            .appending(path: "HITList-2026-12-02.json")
        do {
            try await SyncEngine.move(to: .own, container: container, storeName: store, defaults: defaults, current: .mirror,
                                      backUp: { _ in nowhere }, account: { "acct1:aaaa" }, relaunch: false)
            XCTFail("no kept copy, no move")
        } catch let error as SyncEngine.KeptCopyNotWritten {
            XCTAssertEqual("Nothing moved: \(SyncEngineWords.error(error))",
                           "Nothing moved: the copy of this device's tasks kept before the new sync couldn't be saved.")
        }
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .mirror)
        XCTAssertNil(defaults.string(forKey: SyncEngineMoveFinish.accountKey(store)))
        XCTAssertFalse(defaults.bool(forKey: SyncEngineAutoMove.stayKey(store)))
        // The app's own move: logged, not remembered as moved, tried at a later launch (R1's failure rule).
        var lines: [String] = []
        let run = SyncEngineAutoMove.Runner(
            storeName: store, defaults: defaults,
            live: SyncEngineAutoMove.Live(engine: { .mirror }, byArgument: { false }, inMemory: { false }, mirrorRunning: { true },
                                          signedIn: { true }, caughtUp: { true }, log: { lines.append($0) },
                                          move: { [store, defaults] in
                                              try await SyncEngine.move(to: .own, container: container, storeName: store,
                                                                        defaults: defaults!, current: .mirror,
                                                                        backUp: { _ in nowhere }, relaunch: false)
                                          }),
            look: NoZone(), asker: Go())
        run.evaluate()
        for _ in 0..<4 {
            await run.looking?.value
            await run.asking?.value
            await run.moving?.value
        }
        XCTAssertTrue(run.tried)
        XCTAssertTrue(lines.contains { $0.hasPrefix("The move to the new sync didn't happen: the copy of this device's tasks kept")
            && $0.hasSuffix("HITList tries again at its next launch") }, "\(lines)")
        XCTAssertFalse(SyncEngineAutoMove.movedByItself(store: store, defaults: defaults))
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .mirror)
        // An empty store has no backup and so no copy to keep: it moves, as before.
        try await SyncEngine.move(to: .own, container: container, storeName: store, defaults: defaults, current: .mirror,
                                  backUp: { _ in nil }, relaunch: false)
        XCTAssertEqual(SyncEngineSwitch.nextEngine(storeName: store, defaults: defaults), .own)
    }

    private struct NoZone: SyncEngineZoneLooking { func zoneExists() async throws -> Bool { false } }
    private struct Go: SyncEngineWordAsking { func ask() async -> SyncEngineAutoMove.Word { .go } }

    #if os(iOS)
    /// Round 39, brief 201, on demand (`HITLIST_SHOTS_DIR`; on a simulator `TEST_RUNNER_HITLIST_SHOTS_DIR`): the words this
    /// brief changed, drawn at an iPhone 16's width (393 pt) in the rows that carry them. The states that show them (a
    /// device waiting to join, a sync paused, a first send) need iCloud, which no session reaches: these stand in for
    /// the page. Only views are drawn; nothing is written but the pictures.
    func testPicturesOfTheWordsBrief201Changed() throws {
        let path = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"]
        try XCTSkipUnless(path != nil, "pictures on demand")
        let dir = URL(fileURLWithPath: path!)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func draw(_ name: String, @ViewBuilder _ content: () -> some View) throws {
            let page = VStack(alignment: .leading, spacing: HITSpacing.xl) { content() }
                .padding(.vertical, HITSpacing.xl)
                .padding(.horizontal, HITSpacing.l)
                .frame(width: 393, alignment: .leading)
                .background(Theme.background)
                .foregroundStyle(HITColor.text)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: page)
            renderer.scale = 3
            let png = try XCTUnwrap(renderer.uiImage?.pngData())
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "201 \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try? png.write(to: dir.appendingPathComponent("201 \(name).png"))
        }
        try draw("waiting to join") {
            HITGroup {
                SettingsNote(text: SyncEngineAutoMove.line(zone: .found, moved: false) ?? "")
            }
        }
        for (name, subtitle) in [("reset, offered", ResetLocalCacheGroup.subtitle),
                                 ("reset, sync paused", ResetLocalCacheGroup.pausedSubtitle),
                                 ("reset, not yet in iCloud", ResetLocalCacheGroup.notYetSubtitle)] {
            try draw(name) {
                HITGroup {
                    HITMenuRow("Reset local cache…", subtitle: subtitle, systemImage: "arrow.counterclockwise",
                               role: .destructive, accessory: .none) {}
                        .disabled(name != "reset, offered")
                }
            }
        }
    }
    #endif
}
