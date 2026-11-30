import XCTest
@testable import HITList

final class AppGroupTests: XCTestCase {
    private var suites: [String] = []

    private func makeDefaults() -> UserDefaults {
        let name = "HITListTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func tearDown() {
        for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) }
        suites = []
    }

    func testAppGroupContainerIsAvailable() throws {
        // CI builds unsigned (scripts/test.sh --unsigned), so the host app has no app-group entitlement
        // and macOS hands back a URL whose directory was never created.
        try XCTSkipIf(ProcessInfo.processInfo.environment["HITLIST_UNSIGNED"] == "1",
                      "unsigned build has no app group entitlement")
        let url = try XCTUnwrap(AppGroup.containerURL, "app group entitlement missing")
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    }

    func testSettingsMigrateOnceWithoutOverwriting() {
        let old = makeDefaults(), new = makeDefaults()
        old.set(true, forKey: "disableCloudKit")
        old.set("https://backup.example", forKey: "backup.serverURL")
        old.set(true, forKey: NotificationScheduler.enabledKey)
        old.set("ui state", forKey: "some.ui.state")
        new.set(false, forKey: NotificationScheduler.enabledKey)  // already set in the group: keep it

        AppGroup.migrateSettings(from: old, to: new)

        XCTAssertTrue(new.bool(forKey: "disableCloudKit"))
        XCTAssertEqual(new.string(forKey: "backup.serverURL"), "https://backup.example")
        XCTAssertFalse(new.bool(forKey: NotificationScheduler.enabledKey))
        XCTAssertNil(new.object(forKey: "some.ui.state"))

        old.set(false, forKey: "disableCloudKit")
        AppGroup.migrateSettings(from: old, to: new)
        XCTAssertTrue(new.bool(forKey: "disableCloudKit"), "migration runs once")
    }

    // MARK: Store move

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "HITListTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }
    private func read(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }

    func testMoveStoreMovesStoreAndSidecars() throws {
        let root = try tempDir()
        let old = root.appending(path: "old/HITList.store"), new = root.appending(path: "group/HITList.store")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] { try write("data\(suffix)", to: URL(filePath: old.path + suffix)) }
        try FileManager.default.createDirectory(at: root.appending(path: "old/.HITList_SUPPORT"), withIntermediateDirectories: true)

        XCTAssertTrue(try ModelContainerFactory.moveStore(from: old, to: new))

        for suffix in ["", "-wal", "-shm"] {
            XCTAssertEqual(try read(URL(filePath: new.path + suffix)), "data\(suffix)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: old.path + suffix))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "group/.HITList_SUPPORT").path))
        XCTAssertFalse(try ModelContainerFactory.moveStore(from: old, to: new), "second launch: nothing to move")
    }

    func testMoveStoreNeverOverwritesAnExistingStore() throws {
        let root = try tempDir()
        let old = root.appending(path: "old.store"), new = root.appending(path: "new.store")
        try write("old", to: old)
        try write("new", to: new)
        XCTAssertFalse(try ModelContainerFactory.moveStore(from: old, to: new))
        XCTAssertEqual(try read(new), "new")
        XCTAssertEqual(try read(old), "old")
    }

    func testMoveStoreFinishesAnInterruptedMove() throws {
        let root = try tempDir()
        let old = root.appending(path: "a/HITList.store"), new = root.appending(path: "b/HITList.store")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write("main", to: old)
        try write("wal", to: URL(filePath: new.path + "-wal"))  // moved before the interruption

        XCTAssertTrue(try ModelContainerFactory.moveStore(from: old, to: new))
        XCTAssertEqual(try read(new), "main")
        XCTAssertEqual(try read(URL(filePath: new.path + "-wal")), "wal")
    }

    func testStoreLivesInAppGroupContainer() throws {
        let group = try XCTUnwrap(AppGroup.containerURL)
        let url = try XCTUnwrap(ModelContainerFactory.groupStoreURL)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, group.standardizedFileURL)
        XCTAssertEqual(url.lastPathComponent, "HITList.store")
    }

    // A Debug run on a side store keeps its own settings (supervisor, round 11): before, a session's probe
    // wrote George's real "last Settings pane" into the app group his TestFlight app reads.
    func testTheRealAppUsesTheAppGroupSuite() {
        XCTAssertEqual(AppGroup.suiteName(suffix: nil), AppGroup.id)
        XCTAssertEqual(AppGroup.suiteName(suffix: ""), AppGroup.id)
    }

    func testASideStoreRunUsesASuiteOfItsOwn() {
        XCTAssertEqual(AppGroup.suiteName(suffix: "s52"), AppGroup.id + ".s52")
        // Round 35: only the real store's suite takes what builds before the app group left behind; a side store's
        // starts empty (on George's iPhone the old "default filters are seeded" kept a test's fresh store without them).
        XCTAssertTrue(AppGroup.carriesOldSettings(suffix: nil))
        XCTAssertTrue(AppGroup.carriesOldSettings(suffix: ""))
        XCTAssertFalse(AppGroup.carriesOldSettings(suffix: "s52"))
    }

    /// Round 35: a process that hosts unit tests has a settings suite of its own. On a Mac the Debug build that hosts
    /// them is in the real app's group: with no suffix the tests read George's real settings (his store's move to the
    /// new sync, the morning it happened) and could have written them.
    func testTheTestsNeverUseTheRealAppsSettings() {
        let testFlight = SyncEnvironment(cloudKit: .production, push: "production", channel: .testFlight, build: "34")
        XCTAssertNil(AppGroup.settingsSuffix(environment: [:], build: testFlight), "the real app")
        XCTAssertEqual(AppGroup.settingsSuffix(environment: ["XCTestConfigurationFilePath": "/x"]), AppGroup.testsSuffix)
        XCTAssertEqual(AppGroup.settingsSuffix(environment: ["XCTestConfigurationFilePath": "/x", "HITLIST_STORE_SUFFIX": "s52"]),
                       "s52", "a suffix its launcher named wins")
        XCTAssertEqual(AppGroup.settingsSuffix(environment: ["HITLIST_STORE_SUFFIX": ""], build: testFlight), nil)
        // And this very process: whatever these tests write through `AppGroup.defaults` lands in their own suite.
        XCTAssertNotNil(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"])
        let key = "appGroupTests.probe.\(UUID().uuidString)"
        AppGroup.defaults.set(true, forKey: key)
        defer { AppGroup.defaults.removeObject(forKey: key) }
        XCTAssertNil(UserDefaults(suiteName: AppGroup.id)?.object(forKey: key), "nothing reached the real app's suite")
        XCTAssertNotEqual(AppGroup.suiteName(suffix: "s52"), AppGroup.suiteName(suffix: nil))
    }

    // MARK: The suite follows the store (round 37, brief 177)

    private func build(_ cloudKit: SyncEnvironment.CloudKit, _ channel: SyncEnvironment.Channel) -> SyncEnvironment {
        SyncEnvironment(cloudKit: cloudKit, push: nil, channel: channel, build: "34")
    }

    /// A Development build launched with no suffix (a plain Run from Xcode) opens HITList-Development.store, and its
    /// settings were the real app's: the suite is named once, the first time anything asks for it, and
    /// `SyncRecovery.waitForPreviousInstance()`'s default argument asked one line before
    /// `SyncStoreGuard.isolateDevelopmentStore()` set the suffix. Round 36's inbox then wrote "not connected" into the
    /// real app's suite three seconds into such a launch, and George's ring stopped reaching his real app without a
    /// word. The suite takes the store's suffix from the build itself now, whoever asks first.
    func testADevelopmentBuildsSettingsAreItsOwnWhoeverAsksFirst() {
        for development in [build(.development, .debug), build(.development, .xcode)] {
            // Asked before the guard has set anything: already the store's.
            XCTAssertEqual(AppGroup.settingsSuffix(environment: [:], build: development), SyncStoreGuard.developmentSuffix,
                           development.channel.rawValue)
            XCTAssertEqual(AppGroup.settingsSuffix(environment: ["HITLIST_STORE_SUFFIX": ""], build: development),
                           SyncStoreGuard.developmentSuffix, "an empty suffix is no suffix")
            // Asked after it: the same.
            XCTAssertEqual(AppGroup.settingsSuffix(environment: ["HITLIST_STORE_SUFFIX": "Development"], build: development),
                           SyncStoreGuard.developmentSuffix)
            // A side store its launcher named keeps its own suite, and the tests keep theirs.
            XCTAssertEqual(AppGroup.settingsSuffix(environment: ["HITLIST_STORE_SUFFIX": "r37"], build: development), "r37")
            XCTAssertEqual(AppGroup.settingsSuffix(environment: ["XCTestConfigurationFilePath": "/x"], build: development),
                           AppGroup.testsSuffix)
            XCTAssertEqual(AppGroup.suiteName(suffix: AppGroup.settingsSuffix(environment: [:], build: development)),
                           AppGroup.id + ".Development")
        }
    }

    /// A build a friend has keeps the app group's own suite, to the letter: it holds which sync the store is on.
    /// Every channel the store guard leaves on the real store, and its second lock (a TestFlight or App Store build
    /// that something called Development).
    func testADistributionBuildsSettingsNeverMove() {
        let builds = [build(.production, .testFlight), build(.production, .appStore),
                      build(.development, .testFlight), build(.development, .appStore),
                      build(.unknown, .testFlight), build(.unknown, .appStore), build(.unknown, .unknown),
                      build(.unknown, .debug), build(.unknown, .xcode),
                      build(.production, .debug), build(.production, .xcode), build(.production, .unknown)]
        for build in builds {
            let name = "\(build.cloudKit.rawValue) \(build.channel.rawValue)"
            XCTAssertNil(AppGroup.settingsSuffix(environment: [:], build: build), name)
            XCTAssertNil(AppGroup.settingsSuffix(environment: ["HITLIST_STORE_SUFFIX": ""], build: build), name)
            XCTAssertEqual(AppGroup.suiteName(suffix: AppGroup.settingsSuffix(environment: [:], build: build)), AppGroup.id, name)
            XCTAssertTrue(AppGroup.carriesOldSettings(suffix: AppGroup.settingsSuffix(environment: [:], build: build)), name)
        }
    }

    /// One suffix for the store's file and the settings' suite, for every build and every launcher: what the store
    /// guard leaves the factory with is what the suite is named for.
    func testTheSuiteAndTheStoreTakeOneSuffix() {
        let clouds: [SyncEnvironment.CloudKit] = [.production, .development, .unknown]
        let channels: [SyncEnvironment.Channel] = [.debug, .xcode, .testFlight, .appStore, .unknown]
        let launchers: [[String: String]] = [[:], ["HITLIST_STORE_SUFFIX": ""], ["HITLIST_STORE_SUFFIX": "Development"],
                                             ["HITLIST_STORE_SUFFIX": "schema"], ["HITLIST_STORE_SUFFIX": "r37"]]
        for cloudKit in clouds {
            for channel in channels {
                for launcher in launchers {
                    let build = build(cloudKit, channel)
                    // The store's: the launcher's suffix, else the one the guard sets before the factory reads it.
                    let named = launcher["HITLIST_STORE_SUFFIX"].flatMap { $0.isEmpty ? nil : $0 }
                    let store = named ?? SyncStoreGuard.isolationSuffix(environment: build, processEnvironment: launcher)
                    XCTAssertEqual(AppGroup.settingsSuffix(environment: launcher, build: build), store,
                                   "\(cloudKit.rawValue) \(channel.rawValue) \(launcher)")
                    XCTAssertEqual(ModelContainerFactory.storeName(suffix: store) == ModelContainerFactory.mainStoreName,
                                   AppGroup.suiteName(suffix: AppGroup.settingsSuffix(environment: launcher, build: build)) == AppGroup.id,
                                   "the real store and the real suite go together: \(cloudKit.rawValue) \(channel.rawValue) \(launcher)")
                }
            }
        }
    }

    /// This process's suite was named for the suffix it has now (the tests' own): the check `HITListApp.init` makes
    /// of every Debug launch, once the store's suffix is settled.
    func testTheSuiteInUseIsTheOneThisLaunchWouldName() {
        XCTAssertTrue(AppGroup.suiteFollowsStore)
        XCTAssertEqual(AppGroup.suiteSuffix, AppGroup.testsSuffix)
    }
}
