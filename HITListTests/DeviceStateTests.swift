import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 198 (review 1): the rule that decides whether a process owns the device's pending reminders, badge and
/// backups (`ModelContainerFactory.ownsDeviceState`), proved in both directions, and every duty a real app's launch did
/// in 0.9.21 still done with the ownership the rule gives it. No test here reaches the device's notification centre,
/// badge or documents folder: each duty runs on a folder, a centre or a closure of the test's own.
@MainActor
final class DeviceStateTests: XCTestCase {
    private let fm = FileManager.default
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)  // 2026-05-09
    private let alice = AccountIdentity.key(recordName: "_alice")
    private let bob = AccountIdentity.key(recordName: "_bob")
    private var suiteName: String!
    private var defaults: UserDefaults!
    /// Where the daily backup writes before it moves its file in (round 1): the test's own, never the app's tmp.
    private var stagingRoot: URL!

    override func setUp() async throws {
        suiteName = "HITListTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        stagingRoot = FileManager.default.temporaryDirectory.appending(path: "HITListTests-staging-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: stagingRoot)
    }

    private func tempDir() throws -> URL {
        let dir = fm.temporaryDirectory.appending(path: "HITListTests-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func day(_ n: Int) -> Date { t0.addingTimeInterval(Double(n) * 86_400) }

    /// What a real app's process has in its environment: launchd's on a Mac (Finder, the Dock, the app's own
    /// relaunches), or a Run from Xcode. Never the test configuration, which only the unit-test host is given.
    static let aRealAppsEnvironment: [String: String] = [
        "HOME": "/Users/someone",
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "TMPDIR": "/var/folders/xy/abc/T/",
        "__CFBundleIdentifier": "com.trammells.hitlist",
        "XPC_SERVICE_NAME": "application.com.trammells.hitlist.1.2",
        "OS_ACTIVITY_DT_MODE": "YES",
        "NSUnbufferedIO": "YES",
    ]

    // MARK: The rule, both ways

    func testTheMainStoresOwnLaunchOwnsTheDevicesState() {
        XCTAssertTrue(ModelContainerFactory.ownsDeviceState(isMainStore: true, environment: [:]))
        XCTAssertTrue(ModelContainerFactory.ownsDeviceState(isMainStore: true, environment: Self.aRealAppsEnvironment))
    }

    /// The troubleshooting rows show in a host on a side store, and tests draw them: they must not ask iCloud for anything.
    func testAProcessThatHostsTestsAsksICloudForNoWord() {
        XCTAssertFalse(SyncEngineSwitchRows.asksForTheWord)
    }

    func testTheMainStoreInAProcessThatHostsTestsOwnsNothing() throws {
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState(isMainStore: true, environment: ["XCTestConfigurationFilePath": "/x"]))
        var host = Self.aRealAppsEnvironment
        host["XCTestConfigurationFilePath"] = "/tmp/HITListTests.xctestconfiguration"
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState(isMainStore: true, environment: host))
        // This process is such a host, on the main store: the property hands the rule this process's own values.
        // A run given a store of its own (`TEST_RUNNER_HITLIST_STORE_SUFFIX`, as agents sharing a Mac give theirs) is
        // not on the main store: the rule above is proved either way, the property's own reading only here.
        // (scripts/mac-tests.sh knows these words: a class that says them gets the plain name.)
        try XCTSkipUnless(ModelContainerFactory.isMainStoreOpen, "this host runs on a side store")
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState)
        XCTAssertEqual(ModelContainerFactory.ownsDeviceState,
                       ModelContainerFactory.ownsDeviceState(isMainStore: ModelContainerFactory.isMainStoreOpen,
                                                             environment: ProcessInfo.processInfo.environment))
    }

    func testASideStoreOwnsNothing() {
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState(isMainStore: false, environment: [:]))
        let side = ModelContainerFactory.isMainStore(storeName: ModelContainerFactory.storeName(suffix: "r198"), inMemory: false)
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState(isMainStore: side, environment: Self.aRealAppsEnvironment),
                       "a Debug build's own store")
        let fallback = ModelContainerFactory.isMainStore(storeName: ModelContainerFactory.mainStoreName, inMemory: true)
        XCTAssertFalse(ModelContainerFactory.ownsDeviceState(isMainStore: fallback, environment: Self.aRealAppsEnvironment),
                       "the empty in-memory store a launch falls back on")
    }

    // MARK: What a real app's launch does with it

    private final class FakeCenter: NotificationScheduler.Clearing {
        var pendingRemoved = 0, deliveredRemoved = 0
        var badge: Int?
        func removeAllPendingNotificationRequests() { pendingRemoved += 1 }
        func removeAllDeliveredNotifications() { deliveredRemoved += 1 }
        func setBadgeCount(_ newBadgeCount: Int) async throws { badge = newBadgeCount }
    }

    /// Every duty 0.9.21's real app did, run with the ownership the rule gives a real app's launch: the daily backup,
    /// the backup before a move, a repair or a day's anchoring, the copy kept before a Todoist import, the reminders,
    /// badge and ledger cleared and the backups set aside at an account change (the mirror's road and the engine's),
    /// the reminders and badge cleared at a sign-out. The reminder plan and the badge's count read the same rule as
    /// `NotificationScheduler.bootstrap`'s and `reschedule`'s default, and their pass is the device's own centre, so it is
    /// not run here: a real launch whose reminders and badge are its own says so in its sync log (`ownershipNotice`).
    func testARealAppsLaunchStillDoesEveryDutyItDidIn0921() async throws {
        let owns = ModelContainerFactory.ownsDeviceState(isMainStore: true, environment: Self.aRealAppsEnvironment)
        XCTAssertTrue(owns)
        let dir = try tempDir(), root = try tempDir()
        let defaults: UserDefaults = self.defaults
        let container = ModelContainerFactory.preview()
        container.mainContext.insert(TaskItem(title: "Buy milk"))
        try container.mainContext.save()

        // The daily backup, at an activation.
        await LocalBackup.runIfDue(context: container.mainContext, defaults: defaults, directory: dir, now: t0, ownsBackups: owns,
                                   syncLog: { _, _, _ in }, staging: stagingRoot)?.value
        XCTAssertEqual(LocalBackup.backups(in: dir).map(\.lastPathComponent), [LocalBackup.fileName(for: t0)])
        XCTAssertEqual(defaults.object(forKey: LocalBackup.lastBackupKey) as? Date, t0)
        // The backup before a move, a repair or a day's anchoring, and Settings' "Back up now".
        XCTAssertNotNil(try LocalBackup.run(context: container.mainContext, defaults: defaults, directory: dir, now: day(1), ownsBackups: owns))
        // The copy kept before a Todoist import.
        XCTAssertNotNil(try TodoistImportBackup.take(context: container.mainContext, directory: dir, owns: owns, defaults: defaults, now: day(2)))
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 3)
        XCTAssertEqual(TodoistImportBackup.kept(in: dir).count, 1)

        // An account change on the mirror.
        let center = FakeCenter()
        defaults.set(["a ledger key"], forKey: NotificationScheduler.ledgerKey)
        let cleanup = AccountSwitch.Cleanup(
            clearDraft: { false },
            clearReminders: { await NotificationScheduler.clearForAccountChange(center: center, defaults: defaults, notice: { _ in }) },
            setAsideBackups: { LocalBackup.setAside(previousAccount: $0, currentAccount: $1, directory: dir, root: root, defaults: defaults) },
            forgetCaches: {})
        let report = await AccountSwitch.handleSwitch(from: alice, to: bob, ownsDeviceState: owns, cleanup: cleanup,
                                                      log: { _, _, _ in }, center: NotificationCenter())
        XCTAssertEqual(center.pendingRemoved, 1)
        XCTAssertEqual(center.deliveredRemoved, 1)
        XCTAssertEqual(center.badge, 0)
        XCTAssertNil(defaults.object(forKey: NotificationScheduler.ledgerKey))
        XCTAssertEqual(report.backups, LocalBackup.SetAside(movedAside: 4, restored: 0))
        XCTAssertTrue(LocalBackup.backups(in: dir).isEmpty)
        XCTAssertNil(defaults.object(forKey: LocalBackup.lastBackupKey))

        // A sign-out.
        await AccountSwitch.handleSignOut(ownsDeviceState: owns, cleanup: cleanup, log: { _, _, _ in })
        XCTAssertEqual(center.pendingRemoved, 2)

        // An account change on HITList's own engine: `SyncEngineHost.setAsideBackups` hashes its record names into the
        // same keys and calls this (its own gate and line are AccountSwitchTests'; called from here it wrote its line
        // under the app's name, round 1, review finding 6). Bob's backup leaves, Alice's four come back.
        try Data("{}".utf8).write(to: dir.appending(path: LocalBackup.fileName(for: day(3))))
        LocalBackup.setAside(previousAccount: AccountIdentity.key(recordName: "_bob"), currentAccount: AccountIdentity.key(recordName: "_alice"),
                             directory: dir, root: root, defaults: defaults)
        XCTAssertEqual(LocalBackup.backups(in: dir).count, 3)
        XCTAssertEqual(TodoistImportBackup.kept(in: dir).count, 1)
        XCTAssertEqual(LocalBackup.backups(in: LocalBackup.setAsideFolder(for: bob, in: root)).count, 1)
    }

    /// Every launch whose reminders and badge are its own says so once, positively, in the sync log (`NotificationScheduler
    /// .bootstrap`), and only that: the backups read their own defaults, and the day's backup says itself that it was
    /// written (`LocalBackup.writtenLine`; round 1, review finding 7). No path, no task.
    func testTheLineALaunchThatOwnsTheDevicesStateWrites() {
        XCTAssertEqual(NotificationScheduler.ownershipNotice, "Reminders and badge: this launch owns HITList.store's")
        XCTAssertEqual(LocalBackup.writtenLine(tasks: 3), "Daily backup written (3 tasks)")
    }

    /// The call site: clearing with a test's own centre writes the test's words, never the device's (round 1, review
    /// finding 7: a clearing that always said "the device's centre" failed no test).
    func testClearingWithATestsCentreWritesTheTestsWords() async {
        var lines: [String] = []
        await NotificationScheduler.clearForAccountChange(center: FakeCenter(), defaults: defaults, notice: { lines.append($0) })
        XCTAssertEqual(lines, [NotificationScheduler.accountChangeNotice(isDeviceCentre: false)])
    }

    // MARK: Review 5: the log says what happened, not what a test pretended

    func testATestsCentreNeverWritesTheLineARealClearingWrites() {
        let real = NotificationScheduler.accountChangeNotice(isDeviceCentre: true)
        XCTAssertEqual(real, "Account changed: pending and delivered reminders, the badge and the ledger cleared", "as in 0.9.21")
        let test = NotificationScheduler.accountChangeNotice(isDeviceCentre: false)
        XCTAssertNotEqual(test, real)
        XCTAssertTrue(test.contains("(a test's centre)"))
        XCTAssertFalse(NotificationScheduler.isDeviceCentre(FakeCenter()), "the tests' centres are never taken for the device's")
    }
}
