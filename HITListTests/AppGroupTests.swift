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
        // On the iPhone an unsigned build (GitHub's nights) has no such folder at all; the Mac names one all the same.
        try XCTSkipIf(AppGroup.containerURL == nil && ProcessInfo.processInfo.environment["HITLIST_UNSIGNED"] == "1",
                      "unsigned build has no app group entitlement")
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
        // It landed in the suite named for the suffix this process settled on: `defaults` is built from `suiteSuffix`.
        if ProcessInfo.processInfo.environment["HITLIST_UNSIGNED"] != "1" {
            XCTAssertEqual(UserDefaults(suiteName: AppGroup.suiteName(suffix: AppGroup.suiteSuffix))?.bool(forKey: key), true)
        }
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

    /// One suffix for the store's file and the settings' suite, for every build and every launcher: the suite asked
    /// for before the guard has run, the suite asked for after it, and the name the factory gives the store from what
    /// the launch leaves in the variable all agree, and the real store goes with the real suite and no other.
    func testTheSuiteAndTheStoreTakeOneSuffix() {
        let clouds: [SyncEnvironment.CloudKit] = [.production, .development, .unknown]
        let channels: [SyncEnvironment.Channel] = [.debug, .xcode, .testFlight, .appStore, .unknown]
        let suffixes: [String?] = [nil, "", "Development", "schema", "r37", "uitest-1A2B3C4D", "s_1", "r36.1", "a b", "../x", "s/1"]
        for cloudKit in clouds {
            for channel in channels {
                for suffix in suffixes {
                    let build = build(cloudKit, channel)
                    var launcher: [String: String] = [:]
                    if let suffix { launcher[SyncStoreGuard.suffixVariable] = suffix }
                    let name = "\(cloudKit.rawValue) \(channel.rawValue) \(launcher)"
                    // What `isolateDevelopmentStore` leaves in the variable, which the store's name is read from.
                    var settled = launcher
                    switch SyncStoreGuard.settling(environment: build, processEnvironment: launcher) {
                    case .set(let value): settled[SyncStoreGuard.suffixVariable] = value
                    case .clear: settled[SyncStoreGuard.suffixVariable] = nil
                    case .leave: break
                    }
                    let store = ModelContainerFactory.storeName(suffix: settled[SyncStoreGuard.suffixVariable])
                    let before = AppGroup.settingsSuffix(environment: launcher, build: build)
                    let after = AppGroup.settingsSuffix(environment: settled, build: build)
                    XCTAssertEqual(before, after, "whoever asks first: \(name)")
                    XCTAssertEqual(ModelContainerFactory.storeName(suffix: before), store, "the suite is named for the store: \(name)")
                    XCTAssertEqual(store == ModelContainerFactory.mainStoreName, AppGroup.suiteName(suffix: before) == AppGroup.id,
                                   "the real store and the real suite go together: \(name)")
                    // Every reader that takes the variable as it stands sees what the store's name took: a suffix or none.
                    let left = settled[SyncStoreGuard.suffixVariable].flatMap { $0.isEmpty ? nil : $0 }
                    XCTAssertEqual(left, SyncStoreGuard.validSuffix(left), "nothing unusable is left in the variable: \(name)")
                    // A build a friend has, launched as friends launch it, is the real app.
                    if channel.isDistribution, suffix == nil {
                        XCTAssertEqual(store, ModelContainerFactory.mainStoreName, name)
                        XCTAssertNil(before, name)
                    }
                }
            }
        }
    }

    /// A suffix the store's name can't take is no suffix for anyone (the review of brief 177). Before, "s_1" kept the
    /// guard off ("a side store was named") while the factory fell back to HITList.store: a Development build so
    /// launched opened the real store's file on CloudKit Development, with a side suite.
    func testASuffixTheStoreCantTakeNeverOpensTheRealStoreInADevelopmentBuild() {
        let development = build(.development, .debug), testFlight = build(.production, .testFlight)
        for bad in ["s_1", "r36.1", "a b", "../x", "s/1"] {
            let launcher = [SyncStoreGuard.suffixVariable: bad]
            XCTAssertNil(SyncStoreGuard.validSuffix(bad), bad)
            XCTAssertEqual(ModelContainerFactory.storeName(suffix: bad), ModelContainerFactory.mainStoreName, bad)
            XCTAssertEqual(SyncStoreGuard.isolationSuffix(environment: development, processEnvironment: launcher),
                           SyncStoreGuard.developmentSuffix, "the guard is not put off by it: \(bad)")
            XCTAssertEqual(SyncStoreGuard.settling(environment: development, processEnvironment: launcher), .set("Development"), bad)
            XCTAssertEqual(AppGroup.settingsSuffix(environment: launcher, build: development), "Development", bad)
            // A build a friend has, so launched from a terminal, is the real app to every reader.
            XCTAssertEqual(SyncStoreGuard.settling(environment: testFlight, processEnvironment: launcher), .clear, bad)
            XCTAssertNil(AppGroup.settingsSuffix(environment: launcher, build: testFlight), bad)
        }
        XCTAssertEqual(SyncStoreGuard.settling(environment: development, processEnvironment: [SyncStoreGuard.suffixVariable: "r37"]), .leave)
        XCTAssertEqual(SyncStoreGuard.settling(environment: development, processEnvironment: [:]), .set("Development"))
        XCTAssertEqual(SyncStoreGuard.settling(environment: testFlight, processEnvironment: [:]), .leave)
        XCTAssertEqual(SyncStoreGuard.settling(environment: testFlight, processEnvironment: [SyncStoreGuard.suffixVariable: ""]), .leave)
        XCTAssertEqual(SyncStoreGuard.validSuffix("uitest-1A2B3C4D"), "uitest-1A2B3C4D")
    }

    /// The launch does to the variable what `settling` says: the readers that take it as it stands (the sync log, the
    /// widgets' snapshot and outbox, the share sheet's outbox) depend on it.
    func testTheLaunchSetsClearsOrLeavesTheVariable() {
        let variable = SyncStoreGuard.suffixVariable
        XCTAssertNil(ProcessInfo.processInfo.environment[variable], "the test host runs without a suffix")
        defer { unsetenv(variable) }
        setenv(variable, "s_1", 1)
        XCTAssertNil(SyncStoreGuard.isolateDevelopmentStore(environment: build(.production, .testFlight),
                                                            processEnvironment: ProcessInfo.processInfo.environment))
        XCTAssertNil(ProcessInfo.processInfo.environment[variable], "a suffix no reader can use is taken away")
        setenv(variable, "s_1", 1)
        XCTAssertEqual(SyncStoreGuard.isolateDevelopmentStore(environment: build(.development, .debug),
                                                              processEnvironment: ProcessInfo.processInfo.environment), "Development")
        XCTAssertEqual(ProcessInfo.processInfo.environment[variable], "Development", "and a Development build gets its own")
        setenv(variable, "r37", 1)
        XCTAssertNil(SyncStoreGuard.isolateDevelopmentStore(environment: build(.development, .debug),
                                                            processEnvironment: ProcessInfo.processInfo.environment))
        XCTAssertEqual(ProcessInfo.processInfo.environment[variable], "r37", "a store its launcher named is left")
    }

    #if DEBUG
    /// The baked side store (a Debug build made with HITLIST_WIDGET_SUFFIX) reads a suffix by the same rule: it is
    /// taken unless the launcher named a store a reader can use, and an unusable baked one is none.
    func testTheBakedSideStoreReadsASuffixAsEveryReaderDoes() {
        let variable = SyncStoreGuard.suffixVariable
        XCTAssertEqual(WidgetDebug.bakedSuffix(environment: [:], baked: "widgets"), "widgets")
        XCTAssertEqual(WidgetDebug.bakedSuffix(environment: [variable: ""], baked: "widgets"), "widgets")
        XCTAssertEqual(WidgetDebug.bakedSuffix(environment: [variable: "s_1"], baked: "widgets"), "widgets",
                       "an unusable launcher's suffix is none: the baked store, with sync off, not Development's with sync on")
        XCTAssertNil(WidgetDebug.bakedSuffix(environment: [variable: "r37"], baked: "widgets"),
                     "a launch that names a store of its own keeps it")
        XCTAssertNil(WidgetDebug.bakedSuffix(environment: [:], baked: nil))
        XCTAssertNil(WidgetDebug.bakedSuffix(environment: [:], baked: ""))
        XCTAssertNil(WidgetDebug.bakedSuffix(environment: [:], baked: "w_1"), "an unusable baked suffix is none")
    }
    #endif

    /// The check `HITListApp.init` makes of every Debug launch once the store's suffix is settled: the suite in use
    /// was named for this launch's store. It is false for the fault of 0.9.19, and for a suite named before the baked
    /// side store was adopted.
    func testTheLaunchCheckCatchesASuiteNamedForAnotherStore() {
        let development = build(.development, .debug)
        XCTAssertFalse(AppGroup.follows(named: nil, environment: [SyncStoreGuard.suffixVariable: "Development"], build: development),
                       "0.9.19: named for the real app, one line before the guard")
        XCTAssertFalse(AppGroup.follows(named: "Development", environment: [SyncStoreGuard.suffixVariable: "widgets"], build: development),
                       "named before the baked side store was adopted")
        XCTAssertTrue(AppGroup.follows(named: "Development", environment: [:], build: development))
        XCTAssertTrue(AppGroup.follows(named: "Development", environment: [SyncStoreGuard.suffixVariable: "Development"], build: development))
        XCTAssertTrue(AppGroup.follows(named: nil, environment: [:], build: build(.production, .testFlight)))
        // This process: the tests' own suite, and it follows.
        XCTAssertEqual(AppGroup.suiteSuffix, AppGroup.testsSuffix)
        XCTAssertTrue(AppGroup.suiteFollowsStore)
    }
}
