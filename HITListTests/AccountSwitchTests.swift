import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 42, item 2: one device, two Apple accounts in turn. Two made-up accounts ("_alice", "_bob"); no
/// test touches the device's real notifications, backups or app-group defaults (the macOS test host shares
/// the TestFlight app's bundle ID, and with it its pending reminders).
@MainActor
final class AccountSwitchTests: XCTestCase {
    private let fm = FileManager.default
    private var suiteName: String!
    private var defaults: UserDefaults!
    private let alice = AccountIdentity.key(recordName: "_alice")
    private let bob = AccountIdentity.key(recordName: "_bob")

    override func setUp() async throws {
        suiteName = "HITListTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func tempDir() throws -> URL {
        let dir = fm.temporaryDirectory.appending(path: "HITListTests-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    // MARK: Account identity

    func testAccountKeyIsAStableSaltedHashThatNeverContainsTheRecordName() {
        let name = "_8f2a1c0d9e7b6a5f4e3d2c1b0a998877"
        let key = AccountIdentity.key(recordName: name)
        XCTAssertEqual(key, AccountIdentity.key(recordName: name), "the same account always gives the same key")
        XCTAssertTrue(key.hasPrefix("acct1:"))
        XCTAssertEqual(key.count, "acct1:".count + 32)
        XCTAssertFalse(key.contains(name.dropFirst()), "one-way: the record name isn't in it")
        XCTAssertNotEqual(alice, bob)
    }

    func testTheWatchStoresOnlyTheHash() {
        let watch = AccountWatch(defaults: defaults, storeName: ModelContainerFactory.mainStoreName)
        _ = watch.identify(userRecordName: "_alice")
        let stored = defaults.string(forKey: AccountWatch.recordNameKey)
        XCTAssertEqual(stored, alice)
        XCTAssertFalse(defaults.dictionaryRepresentation().values.contains { "\($0)".contains("_alice") },
                       "no raw record name anywhere in defaults")
    }

    func testARawRecordNameFromAnOlderBuildStillCountsAsTheSameAccount() {
        defaults.set("_alice", forKey: AccountWatch.recordNameKey)  // 0.5.0 stored the raw name
        let watch = AccountWatch(defaults: defaults, storeName: ModelContainerFactory.mainStoreName)
        XCTAssertFalse(watch.identify(userRecordName: "_alice").isSwitch, "upgrading isn't a switch")
        XCTAssertEqual(defaults.string(forKey: AccountWatch.recordNameKey), alice, "rewritten as the hash")
        let next = watch.identify(userRecordName: "_bob")
        XCTAssertTrue(next.isSwitch)
        XCTAssertEqual(next.previous, alice)
        XCTAssertEqual(next.account, bob)
    }

    func testEachStoreRemembersItsOwnAccount() {
        let real = AccountWatch(defaults: defaults, storeName: ModelContainerFactory.mainStoreName)
        let debug = AccountWatch(defaults: defaults, storeName: "HITList-Development.store")
        _ = real.identify(userRecordName: "_alice")
        _ = debug.identify(userRecordName: "_alice")
        XCTAssertTrue(debug.identify(userRecordName: "_bob").isSwitch, "the Debug build notices first…")
        XCTAssertTrue(real.identify(userRecordName: "_bob").isSwitch, "…and the TestFlight build still notices too")
        XCTAssertEqual(real.accountKeyName, AccountWatch.recordNameKey, "the real store keeps 0.5.0's key")
    }

    func testFirstAccountEverSeenIsNotASwitch() {
        let watch = AccountWatch(defaults: defaults)
        let first = watch.identify(userRecordName: "_alice")
        XCTAssertFalse(first.isSwitch)
        XCTAssertNil(first.previous)
        XCTAssertEqual(watch.update(userRecordName: "_alice", shown: nil), nil)
        XCTAssertEqual(watch.update(userRecordName: "_bob", shown: nil), .switched)
    }

    // MARK: The switch

    private final class Calls {
        var draft = 0, reminders = 0, backups: [(String, String)] = [], caches = 0
        var lines: [(String, SyncLogEntry.Level, [String: String])] = []
    }

    private func cleanup(_ calls: Calls, hadDraft: Bool = true) -> AccountSwitch.Cleanup {
        AccountSwitch.Cleanup(
            clearDraft: { calls.draft += 1; return hadDraft },
            clearReminders: { calls.reminders += 1 },
            setAsideBackups: { calls.backups.append(($0, $1)); return LocalBackup.SetAside(movedAside: 3, restored: 1) },
            forgetCaches: { calls.caches += 1 })
    }

    func testASwitchClearsDraftRemindersBackupsAndCachesAndSaysSoWithoutIDs() async {
        let calls = Calls()
        let center = NotificationCenter()
        var posted = 0
        let observer = center.addObserver(forName: .accountDidSwitch, object: nil, queue: nil) { _ in posted += 1 }
        defer { center.removeObserver(observer) }

        let report = await AccountSwitch.handleSwitch(from: alice, to: bob, ownsDeviceState: true, cleanup: cleanup(calls),
                                                      log: { calls.lines.append(($0, $1, $2)) }, center: center)

        XCTAssertEqual(calls.draft, 1)
        XCTAssertEqual(calls.reminders, 1)
        XCTAssertEqual(calls.caches, 1)
        XCTAssertEqual(calls.backups.map(\.0), [alice])
        XCTAssertEqual(calls.backups.map(\.1), [bob])
        XCTAssertEqual(report.backups, LocalBackup.SetAside(movedAside: 3, restored: 1))
        XCTAssertEqual(posted, 1, "views holding the other account's card or toast are told")
        XCTAssertEqual(calls.lines.count, 1)
        let line = calls.lines[0]
        XCTAssertEqual(line.0, "Account changed: local drafts and reminders cleared")
        XCTAssertEqual(line.1, .notice)
        XCTAssertEqual(line.2, ["draft": "cleared", "reminders": "cleared", "backups": "3 set aside, 1 restored"])
        let text = ([line.0] + line.2.keys + line.2.values).joined(separator: " ")
        XCTAssertFalse(text.contains("acct1:") || text.contains("_alice") || text.contains("_bob"), "never an id")
    }

    /// Brief 160 (147 F6): on HITList's own engine the engine's backup sets the previous account's backups aside, in
    /// the brain's order; the monitor's switch does the rest and leaves the backups alone, so the two never race.
    func testOnTheEngineTheSwitchLeavesTheBackupsToTheEngine() async {
        let calls = Calls()
        let report = await AccountSwitch.handleSwitch(from: alice, to: bob, ownsDeviceState: true, setsAsideBackups: false,
                                                      cleanup: cleanup(calls), log: { calls.lines.append(($0, $1, $2)) },
                                                      center: NotificationCenter())
        XCTAssertTrue(calls.backups.isEmpty, "the engine's backup sets them aside")
        XCTAssertEqual(calls.reminders, 1)
        XCTAssertEqual(calls.draft, 1)
        XCTAssertEqual(calls.caches, 1)
        XCTAssertEqual(report.backups, LocalBackup.SetAside())
        XCTAssertEqual(calls.lines.first?.2["backups"], "set aside with the backup before the switch")
    }

    /// The engine's host: at a switch, its backup first, then the previous account's backups set aside (keyed by
    /// the hashed account ids), and nothing set aside when the backup failed or for a sign-out.
    func testTheEnginesBackupAtASwitchSetsThePreviousAccountsBackupsAside() async throws {
        final class Order: @unchecked Sendable { var lines: [String] = []; var failing = false }
        struct Broke: Error {}
        let order = Order()
        let host = SyncEngineHost(backUp: { reason in
            order.lines.append("backup \(reason.rawValue)")
            if order.failing { throw Broke() }
        }, setAside: { previous, current in order.lines.append("aside \(previous) \(current)") })
        try await host.willRemoveLocalData(reason: .accountSwitched, switchingFrom: "_alice", to: "_bob")
        XCTAssertEqual(order.lines, ["backup accountSwitched", "aside _alice _bob"])
        order.lines = []
        try await host.willRemoveLocalData(reason: .signedOut, switchingFrom: "_alice", to: nil)
        XCTAssertEqual(order.lines, ["backup signedOut"])
        order.lines = []
        order.failing = true
        do {
            try await host.willRemoveLocalData(reason: .accountSwitched, switchingFrom: "_alice", to: "_bob")
            XCTFail("the backup failed")
        } catch {}
        XCTAssertEqual(order.lines, ["backup accountSwitched"], "nothing set aside when the backup failed")
        host.finish()
    }

    /// The live setting aside keys the folders by the hashed ids, and only for the real store.
    func testTheEnginesSettingAsideUsesTheHashedAccounts() throws {
        let dir = try tempDir(), root = try tempDir()
        try Data("{}".utf8).write(to: dir.appending(path: "HITList-2026-11-16.json"))
        defaults.set(Date(), forKey: LocalBackup.lastBackupKey)
        SyncEngineHost.setAsideBackups(previous: "_alice", current: "_bob", ownsBackups: true, directory: dir, root: root,
                                       defaults: defaults, syncLog: { _, _, _ in })
        let aside = LocalBackup.backups(in: LocalBackup.setAsideFolder(for: alice, in: root))
        XCTAssertEqual(aside.map(\.lastPathComponent), ["HITList-2026-11-16.json"])
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey), "the day's backup is not marked done")
        try Data("{}".utf8).write(to: dir.appending(path: "HITList-2026-11-17.json"))
        SyncEngineHost.setAsideBackups(previous: "_bob", current: "_alice", ownsBackups: false, directory: dir, root: root,
                                       defaults: defaults, syncLog: { _, _, _ in })
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 1, "a side store's run leaves the real backups alone")
    }

    /// Brief 198, round 1 (review finding 5): on the engine the monitor's switch line leaves the backups to the engine,
    /// so a backup that could not move reaches the person's sync log from the engine's own setting aside, as an error;
    /// when every one moved, nothing more is written.
    func testOnTheEngineABackupThatCouldNotMoveReachesTheSyncLog() throws {
        let dir = try tempDir(), root = try tempDir()
        let aliceFolder = LocalBackup.setAsideFolder(for: alice, in: root)
        try fm.createDirectory(at: aliceFolder, withIntermediateDirectories: true)
        try backup("HITList-2026-11-16.json", in: aliceFolder, "alice earlier")
        try backup("HITList-2026-11-16.json", in: dir, "alice today")
        try backup("HITList-2026-11-17.json", in: dir, "alice next day")
        var lines: [(String, SyncLogEntry.Level, [String: String])] = []

        SyncEngineHost.setAsideBackups(previous: "_alice", current: "_bob", ownsBackups: true, directory: dir, root: root,
                                       defaults: defaults, syncLog: { lines.append(($0, $1, $2)) })
        XCTAssertEqual(lines.map(\.0), ["Account changed: 1 backup(s) could not be moved"])
        XCTAssertEqual(lines.first?.1, .error)
        XCTAssertEqual(lines.first?.2, ["backups": "1 set aside, 0 restored, 1 of the previous account's still in the backups folder"])

        lines = []
        SyncEngineHost.setAsideBackups(previous: "_bob", current: "_carol", ownsBackups: true, directory: dir, root: root,
                                       defaults: defaults, syncLog: { lines.append(($0, $1, $2)) })
        XCTAssertTrue(lines.isEmpty, "everything moved: the engine's own line in the system log is enough")
    }

    func testASideStoreClearsOnlyItsOwnDraft() async {
        let calls = Calls()
        let report = await AccountSwitch.handleSwitch(from: alice, to: bob, ownsDeviceState: false, cleanup: cleanup(calls, hadDraft: false),
                                                      log: { calls.lines.append(($0, $1, $2)) }, center: NotificationCenter())
        XCTAssertEqual(calls.draft, 1)
        XCTAssertEqual(calls.reminders, 0, "a Debug build's run never touches the TestFlight app's reminders")
        XCTAssertTrue(calls.backups.isEmpty, "nor its backups")
        XCTAssertFalse(report.ownsDeviceState)
        XCTAssertEqual(calls.lines.first?.0, "Account changed: local drafts cleared")
        XCTAssertEqual(calls.lines.first?.2["draft"], "none")
    }

    func testSignOutClearsRemindersOnly() async {
        let calls = Calls()
        await AccountSwitch.handleSignOut(ownsDeviceState: true, cleanup: cleanup(calls), log: { calls.lines.append(($0, $1, $2)) })
        XCTAssertEqual(calls.reminders, 1)
        XCTAssertEqual(calls.draft, 0, "the same person usually signs back in: the card stays")
        XCTAssertTrue(calls.backups.isEmpty)
        XCTAssertEqual(calls.lines.map(\.0), ["Signed out of iCloud: reminders and badge cleared"])

        let other = Calls()
        await AccountSwitch.handleSignOut(ownsDeviceState: false, cleanup: cleanup(other), log: { other.lines.append(($0, $1, $2)) })
        XCTAssertEqual(other.reminders, 0)
        XCTAssertTrue(other.lines.isEmpty)
    }

    // MARK: Drafts

    func testAlicesStickyDraftIsGoneForBob() {
        let store = ModelContainerFactory.mainStoreName
        let card = UUID()
        QuickAddDraftStore.save(QuickAddDraft(context: .inbox, text: "Alice's surprise party"), card: card, to: defaults, storeName: store)
        XCTAssertNotNil(QuickAddDraftStore.draft(for: card, from: defaults, storeName: store))
        XCTAssertTrue(AccountSwitch.clearDraft(defaults: defaults, storeName: store))
        XCTAssertNil(QuickAddDraftStore.load(from: defaults, storeName: store), "Bob's next launch doesn't reopen it")
        XCTAssertFalse(AccountSwitch.clearDraft(defaults: defaults, storeName: store), "nothing left")
    }

    // MARK: Reminders

    private final class FakeCenter: NotificationScheduler.Clearing {
        var pendingRemoved = 0, deliveredRemoved = 0
        var badge: Int?
        func removeAllPendingNotificationRequests() { pendingRemoved += 1 }
        func removeAllDeliveredNotifications() { deliveredRemoved += 1 }
        func setBadgeCount(_ newBadgeCount: Int) async throws { badge = newBadgeCount }
    }

    func testRemindersBadgeAndLedgerAreCleared() async {
        defaults.set(["\(UUID().uuidString)@800000000"], forKey: NotificationScheduler.ledgerKey)
        let center = FakeCenter()
        await NotificationScheduler.clearForAccountChange(center: center, defaults: defaults, notice: { _ in })
        XCTAssertEqual(center.pendingRemoved, 1, "Alice's reminders and morning summary")
        XCTAssertEqual(center.deliveredRemoved, 1, "and the ones already in Notification Center")
        XCTAssertEqual(center.badge, 0)
        XCTAssertNil(defaults.object(forKey: NotificationScheduler.ledgerKey), "her task ids are forgotten")
    }

    // MARK: Backups

    private func backup(_ name: String, in dir: URL, _ text: String = "{}") throws {
        try Data(text.utf8).write(to: dir.appending(path: name))
    }

    func testBackupsFollowTheirAccountAndNothingIsDeleted() throws {
        let documents = try tempDir(), root = try tempDir()
        try backup("HITList-2026-11-01.json", in: documents, "alice 1")
        try backup("HITList-2026-11-02.json", in: documents, "alice 2")
        try backup("notes.txt", in: documents)
        defaults.set(Date(), forKey: LocalBackup.lastBackupKey)

        // Alice → Bob: Alice's backups leave the visible folder.
        let toBob = LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: documents, root: root, defaults: defaults)
        XCTAssertEqual(toBob, LocalBackup.SetAside(movedAside: 2, restored: 0))
        XCTAssertTrue(LocalBackup.backups(in: documents).isEmpty, "Bob can't open Alice's backups in Files")
        XCTAssertTrue(fm.fileExists(atPath: documents.appending(path: "notes.txt").path), "other files stay")
        let aliceFolder = LocalBackup.setAsideFolder(for: alice, in: root)
        XCTAssertEqual(LocalBackup.backups(in: aliceFolder).count, 2)
        XCTAssertFalse(aliceFolder.lastPathComponent.contains(":"))
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey), "Bob's data gets its own backup soon")

        // Bob backs up, then Alice signs back in: hers return, his are set aside.
        try backup("HITList-2026-11-03.json", in: documents, "bob 1")
        try backup("HITList-2026-11-02.json", in: documents, "bob same day")
        let toAlice = LocalBackup.setAside(previousAccount: bob, currentAccount: alice, directory: documents, root: root, defaults: defaults)
        XCTAssertEqual(toAlice, LocalBackup.SetAside(movedAside: 2, restored: 2))
        let names = LocalBackup.backups(in: documents).map(\.lastPathComponent)
        XCTAssertEqual(names, ["HITList-2026-11-01.json", "HITList-2026-11-02.json"])
        XCTAssertEqual(try String(contentsOf: documents.appending(path: "HITList-2026-11-02.json"), encoding: .utf8), "alice 2")
        XCTAssertEqual(LocalBackup.backups(in: LocalBackup.setAsideFolder(for: bob, in: root)).count, 2)
    }

    /// Round 38: the copy kept before a Todoist import holds the same account's tasks as the daily backups do, so it
    /// leaves with them and comes back with them.
    func testTheCopyKeptBeforeATodoistImportFollowsItsAccountToo() throws {
        let documents = try tempDir(), root = try tempDir()
        let kept = "HITList before Todoist import 2026-12-02 14-30-05.json"
        try backup("HITList-2026-12-02.json", in: documents, "alice daily")
        try backup(kept, in: documents, "alice before her import")
        XCTAssertEqual(TodoistImportBackup.kept(in: documents).map(\.lastPathComponent), [kept])

        let toBob = LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: documents, root: root, defaults: defaults)
        XCTAssertEqual(toBob, LocalBackup.SetAside(movedAside: 2, restored: 0))
        XCTAssertTrue(TodoistImportBackup.kept(in: documents).isEmpty, "Bob's folder holds none of Alice's tasks")
        XCTAssertEqual(TodoistImportBackup.kept(in: LocalBackup.setAsideFolder(for: alice, in: root)).count, 1)

        let toAlice = LocalBackup.setAside(previousAccount: bob, currentAccount: alice, directory: documents, root: root, defaults: defaults)
        XCTAssertEqual(toAlice, LocalBackup.SetAside(movedAside: 0, restored: 2))
        XCTAssertEqual(try String(contentsOf: documents.appending(path: kept), encoding: .utf8), "alice before her import")
    }

    func testABackupNeverOverwritesOneOfTheSameName() throws {
        let documents = try tempDir(), root = try tempDir()
        let aliceFolder = LocalBackup.setAsideFolder(for: alice, in: root)
        try fm.createDirectory(at: aliceFolder, withIntermediateDirectories: true)
        try backup("HITList-2026-11-01.json", in: aliceFolder, "alice earlier")
        try backup("HITList-2026-11-01.json", in: documents, "alice today")
        let result = LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: documents, root: root, defaults: defaults)
        XCTAssertEqual(result.movedAside, 0, "the name is taken: the file stays where it is")
        XCTAssertEqual(result, LocalBackup.SetAside(movedAside: 0, restored: 0, leftBehind: 1), "and it is counted (brief 198)")
        XCTAssertEqual(try String(contentsOf: aliceFolder.appending(path: "HITList-2026-11-01.json"), encoding: .utf8), "alice earlier")
        XCTAssertEqual(try String(contentsOf: documents.appending(path: "HITList-2026-11-01.json"), encoding: .utf8), "alice today")
    }

    /// Brief 198 (review 3): a file that cannot move either way is counted, on each side, and nothing is renamed,
    /// replaced or deleted. Alice's day cannot leave (her folder holds one of that name), so Bob's of the same name
    /// cannot come back.
    func testAFileThatCannotMoveIsCountedOnEachSide() throws {
        let documents = try tempDir(), root = try tempDir()
        let aliceFolder = LocalBackup.setAsideFolder(for: alice, in: root)
        let bobFolder = LocalBackup.setAsideFolder(for: bob, in: root)
        try fm.createDirectory(at: aliceFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: bobFolder, withIntermediateDirectories: true)
        try backup("HITList-2026-11-01.json", in: aliceFolder, "alice earlier")
        try backup("HITList-2026-11-01.json", in: documents, "alice today")
        try backup("HITList-2026-11-02.json", in: documents, "alice next day")
        try backup("HITList-2026-11-01.json", in: bobFolder, "bob")
        try backup("HITList-2026-10-31.json", in: bobFolder, "bob before")

        let result = LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: documents, root: root, defaults: defaults)
        XCTAssertEqual(result, LocalBackup.SetAside(movedAside: 1, restored: 1, leftBehind: 1, notRestored: 1))
        XCTAssertEqual(result.couldNotMove, 2)
        XCTAssertEqual(try String(contentsOf: documents.appending(path: "HITList-2026-11-01.json"), encoding: .utf8), "alice today")
        XCTAssertEqual(try String(contentsOf: bobFolder.appending(path: "HITList-2026-11-01.json"), encoding: .utf8), "bob")
        XCTAssertEqual(try String(contentsOf: aliceFolder.appending(path: "HITList-2026-11-01.json"), encoding: .utf8), "alice earlier")
        XCTAssertEqual(try String(contentsOf: aliceFolder.appending(path: "HITList-2026-11-02.json"), encoding: .utf8), "alice next day")
        XCTAssertEqual(try String(contentsOf: documents.appending(path: "HITList-2026-10-31.json"), encoding: .utf8), "bob before")
    }

    /// Brief 198, round 1 (review finding 6): every line a set-aside writes in the app's log names a test's folder as
    /// such, the notice too, so a hosted test never writes what a real account change would; the device's own folder
    /// keeps 0.9.21's words.
    func testTheSetAsideLinesNameATestsFolderAsSuch() throws {
        let dir = try tempDir()
        XCTAssertEqual(LocalBackup.whose(dir), " (a test's folder)")
        XCTAssertEqual(LocalBackup.whose(LocalBackup.directory), "")
        let real = LocalBackup.setAsideSummary(LocalBackup.SetAside(movedAside: 2, restored: 1), whose: LocalBackup.whose(LocalBackup.directory))
        XCTAssertEqual(real.notice, "Account changed: 2 backup(s) set aside, 1 restored", "0.9.21's words")
        XCTAssertNil(real.error)
        let test = LocalBackup.setAsideSummary(LocalBackup.SetAside(movedAside: 2, restored: 1, leftBehind: 1), whose: LocalBackup.whose(dir))
        XCTAssertEqual(test.notice, "Account changed (a test's folder): 2 backup(s) set aside, 1 restored")
        XCTAssertTrue(test.error?.hasPrefix("Account changed (a test's folder): 1 of the previous account's") == true)
    }

    /// Brief 198, round 2 (review item 3): the tag is pinned where `setAside` writes its lines, not only in the words:
    /// with a test's folder, every line it writes says so (both files that stayed, the notice and the summary error).
    func testEveryLineATestsSetAsideWritesNamesTheTestsFolder() throws {
        let documents = try tempDir(), root = try tempDir()
        let aliceFolder = LocalBackup.setAsideFolder(for: alice, in: root)
        let bobFolder = LocalBackup.setAsideFolder(for: bob, in: root)
        try fm.createDirectory(at: aliceFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: bobFolder, withIntermediateDirectories: true)
        try backup("HITList-2026-11-01.json", in: aliceFolder, "alice earlier")
        try backup("HITList-2026-11-01.json", in: documents, "alice today")
        try backup("HITList-2026-11-01.json", in: bobFolder, "bob")
        var lines: [(text: String, isError: Bool)] = []

        LocalBackup.setAside(previousAccount: alice, currentAccount: bob, directory: documents, root: root, defaults: defaults,
                             lines: { lines.append(($0, $1)) })
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines.filter(\.isError).count, 3)
        for line in lines { XCTAssertTrue(line.text.contains("(a test's folder)"), line.text) }
        XCTAssertEqual(lines.first { !$0.isError }?.text, "Account changed (a test's folder): 0 backup(s) set aside, 0 restored")
    }

    /// Brief 198, round 1 (review finding 3): the error line is true. Nothing is renamed, replaced or deleted by the
    /// set-aside, but a file left in the backups folder sits among the next account's, whose backups may replace it or
    /// rotate it out; the line says so instead of promising it is safe there.
    func testTheErrorLineSaysWhatMayHappenToAFileLeftBehind() {
        let error = LocalBackup.setAsideSummary(LocalBackup.SetAside(movedAside: 1, restored: 0, leftBehind: 1), whose: "").error
        XCTAssertEqual(error, "Account changed: 1 of the previous account's backup(s) still in the backups folder, 0 of this account's still set aside; nothing was renamed, replaced or deleted now, but those in the backups folder may be replaced or rotated out by this account's backups")
    }

    /// The switch's line says so, as an error, when a backup stayed where it was; when every one moved, its words and
    /// fields are 0.9.21's (`testASwitchClearsDraftRemindersBackupsAndCachesAndSaysSoWithoutIDs`).
    func testTheSwitchsLineIsAnErrorWhenABackupCouldNotMove() async {
        let calls = Calls()
        let stuck = AccountSwitch.Cleanup(
            clearDraft: { true }, clearReminders: {},
            setAsideBackups: { _, _ in LocalBackup.SetAside(movedAside: 2, restored: 0, leftBehind: 1) },
            forgetCaches: {})
        await AccountSwitch.handleSwitch(from: alice, to: bob, ownsDeviceState: true, cleanup: stuck,
                                         log: { calls.lines.append(($0, $1, $2)) }, center: NotificationCenter())
        XCTAssertEqual(calls.lines.count, 1)
        XCTAssertEqual(calls.lines.first?.0, "Account changed: local drafts and reminders cleared, but 1 backup(s) could not be moved")
        XCTAssertEqual(calls.lines.first?.1, .error)
        XCTAssertEqual(calls.lines.first?.2["backups"], "2 set aside, 0 restored, 1 of the previous account's still in the backups folder")
        XCTAssertEqual(AccountSwitch.backupsText(LocalBackup.SetAside(movedAside: 0, restored: 3, notRestored: 2)),
                       "0 set aside, 3 restored, 2 of this account's still set aside")
    }

    // MARK: Popouts (supervisor follow-up to brief 42)

    func testAnAccountSwitchClosesTheOpenCardAndDropsTheUndoToast() {
        let center = NotificationCenter()
        let popouts = PopoutController(draftDefaults: defaults, center: center)
        popouts.openQuickAdd()
        _ = popouts.toast.add(CompletedTask(id: UUID(), title: "Alice's task", revert: .uncomplete))
        XCTAssertTrue(popouts.state.isQuickAddOpen)
        center.post(name: .accountDidSwitch, object: nil)
        XCTAssertFalse(popouts.state.isQuickAddOpen, "the previous person's card is gone")
        XCTAssertTrue(popouts.toast.completed.isEmpty, "and their Undo toast, without undoing anything")
        XCTAssertNil(popouts.listToast)
    }
}
