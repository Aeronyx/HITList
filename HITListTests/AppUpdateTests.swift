#if os(macOS)
import XCTest
@testable import HITList

/// Brief 186: the Mac's update dot. Which state wins, what counts as newer, the thirty minutes, once a day, a failed
/// fetch is silence, a Debug or suffixed build never asks, the receipt decides whom to ask, nothing restarts over
/// typing, and the bundle on disk read fresh and watched.
@MainActor
final class AppUpdateTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!
    private let running = AppBuild(version: "0.9.21", build: 36)
    private var defaults: UserDefaults!
    private var suite = ""
    private var folder: URL!

    override func setUp() async throws {
        suite = "AppUpdateTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appending(path: "AppUpdateTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "HITList.app/Contents"), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private var bundleURL: URL { folder.appending(path: "HITList.app") }

    private func writeInfo(version: String, build: String) throws {
        let plist: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleVersion": build, "CFBundleIdentifier": "com.trammells.hitlist"]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        // As an installer or Xcode does: a new file renamed over the old one.
        let temp = bundleURL.appending(path: "Contents/Info.plist.tmp")
        try data.write(to: temp)
        _ = try FileManager.default.replaceItemAt(bundleURL.appending(path: "Contents/Info.plist"), withItemAt: temp)
    }

    private func release(_ version: String, build: Int?, minutesAgo: Double) -> AppRelease {
        AppRelease(version: version, build: build, released: now.addingTimeInterval(-minutesAgo * 60))
    }

    // MARK: - Which state wins

    func testReadyWinsOverReleased() {
        let disk = AppBuild(version: "0.9.22", build: 37)
        let state = AppUpdateRules.state(running: running, onDisk: disk, release: release("0.9.23", build: 38, minutesAgo: 120),
                                         source: .projectFile, now: now)
        XCTAssertEqual(state, .ready(disk))
    }

    func testReleasedWhenNothingNewerOnDisk() {
        let out = release("0.9.22", build: 37, minutesAgo: 120)
        XCTAssertEqual(AppUpdateRules.state(running: running, onDisk: running, release: out, source: .projectFile, now: now),
                       .released(out, .projectFile))
    }

    func testNothingWhenNothingIsNewer() {
        XCTAssertEqual(AppUpdateRules.state(running: running, onDisk: running, release: nil, source: .projectFile, now: now), .none)
        XCTAssertEqual(AppUpdateRules.state(running: running, onDisk: nil, release: release("0.9.21", build: 36, minutesAgo: 600),
                                            source: .projectFile, now: now), .none)
    }

    // MARK: - What counts as newer

    func testOnlyAHigherBuildOnDiskIsReady() {
        XCTAssertTrue(AppUpdateRules.isNewer(AppBuild(version: "0.9.21", build: 37), than: running))
        XCTAssertFalse(AppUpdateRules.isNewer(AppBuild(version: "0.9.21", build: 36), than: running))
        // Review 1, item 10: the version first, then the build (a build count that starts again at 1.0 still counts).
        XCTAssertTrue(AppUpdateRules.isNewer(AppBuild(version: "0.9.22", build: 35), than: running), "a higher version is newer whatever its build")
        XCTAssertTrue(AppUpdateRules.isNewer(AppBuild(version: "1.0", build: 1), than: running))
        XCTAssertFalse(AppUpdateRules.isNewer(AppBuild(version: "0.9.20", build: 99), than: running), "a lower version is not newer")
        XCTAssertFalse(AppUpdateRules.isNewer(nil, than: running))
    }

    func testTheProjectFileCountsTheVersionThenTheBuild() {
        XCTAssertTrue(AppUpdateRules.counts(release("0.9.22", build: 37, minutesAgo: 60), source: .projectFile, running: running, now: now))
        XCTAssertTrue(AppUpdateRules.counts(release("1.0", build: 1, minutesAgo: 60), source: .projectFile, running: running, now: now),
                      "a build count that starts again at 1.0 still counts")
        XCTAssertTrue(AppUpdateRules.counts(release("0.9.21", build: 37, minutesAgo: 60), source: .projectFile, running: running, now: now),
                      "the same version, a higher build")
        XCTAssertFalse(AppUpdateRules.counts(release("0.9.21", build: 36, minutesAgo: 60), source: .projectFile, running: running, now: now))
        XCTAssertFalse(AppUpdateRules.counts(release("0.9.20", build: 99, minutesAgo: 60), source: .projectFile, running: running, now: now))
    }

    func testTheStoreCountsOnlyAHigherVersion() {
        XCTAssertTrue(AppUpdateRules.counts(release("0.9.22", build: nil, minutesAgo: 60), source: .appleLookup, running: running, now: now))
        XCTAssertTrue(AppUpdateRules.counts(release("1.0", build: nil, minutesAgo: 60), source: .appleLookup, running: running, now: now))
        XCTAssertFalse(AppUpdateRules.counts(release("0.9.21", build: 99, minutesAgo: 60), source: .appleLookup, running: running, now: now))
        XCTAssertFalse(AppUpdateRules.counts(release("0.9.3", build: nil, minutesAgo: 60), source: .appleLookup, running: running, now: now),
                       "0.9.3 is older than 0.9.21: numbers, not letters")
    }

    func testVersionsCompareByNumbers() {
        XCTAssertEqual(AppUpdateRules.compare("0.9.22", "0.9.21"), .orderedDescending)
        XCTAssertEqual(AppUpdateRules.compare("0.9.21", "0.9.21.0"), .orderedSame)
        XCTAssertEqual(AppUpdateRules.compare("0.9.9", "0.9.10"), .orderedAscending)
        XCTAssertEqual(AppUpdateRules.compare("1.0", "0.9.21"), .orderedDescending)
    }

    // MARK: - The thirty minutes

    func testAReleaseUnderThirtyMinutesOldIsNotBelievedYet() {
        XCTAssertFalse(AppUpdateRules.counts(release("0.9.22", build: 37, minutesAgo: 29), source: .projectFile, running: running, now: now))
        XCTAssertTrue(AppUpdateRules.counts(release("0.9.22", build: 37, minutesAgo: 31), source: .projectFile, running: running, now: now))
        XCTAssertFalse(AppUpdateRules.counts(release("0.9.22", build: 37, minutesAgo: -60), source: .projectFile, running: running, now: now),
                       "a time to come is not believed")
        XCTAssertFalse(AppUpdateRules.counts(AppRelease(version: "0.9.22", build: 37, released: nil), source: .projectFile, running: running, now: now),
                       "the project's file always says when")
    }

    // MARK: - Once a day

    func testOnceADay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let today = AppUpdateRules.dayKey(now, calendar: calendar)
        XCTAssertEqual(today, "2026-12-02")
        XCTAssertTrue(AppUpdateRules.isDue(lastCheckDay: nil, now: now, calendar: calendar))
        XCTAssertFalse(AppUpdateRules.isDue(lastCheckDay: today, now: now, calendar: calendar))
        XCTAssertFalse(AppUpdateRules.isDue(lastCheckDay: today, now: now.addingTimeInterval(8 * 3600), calendar: calendar))
        XCTAssertTrue(AppUpdateRules.isDue(lastCheckDay: today, now: now.addingTimeInterval(24 * 3600), calendar: calendar))
    }

    func testASecondActivationTheSameDayDoesNotAskAgain() async {
        var asked = 0
        let file = Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-02T12:00:00Z"}"#.utf8)
        let update = makeUpdate(source: .projectFile) { _ in asked += 1; return file }
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(update.state, .released(AppRelease(version: "0.9.22", build: 37, released: ISO8601DateFormatter().date(from: "2026-12-02T12:00:00Z")), .projectFile))
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        // A new launch the same day: what the check said is kept, and it does not ask.
        let again = makeUpdate(source: .projectFile) { _ in asked += 1; return file }
        again.refresh(.launch)
        await again.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(again.state, update.state)
    }

    func testAReleaseTooNewToBelieveIsKeptAndBelievedLaterWithoutAskingAgain() async {
        var clock = now
        var asked = 0
        let file = Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-02T14:50:00Z"}"#.utf8) // ten minutes before `now`
        let update = makeUpdate(source: .projectFile, clock: { clock }) { _ in asked += 1; return file }
        await update.checkOutsideIfDue()
        XCTAssertEqual(update.state, .none)
        clock = now.addingTimeInterval(25 * 60)
        update.refresh(.becameActive)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertNotEqual(update.state, .none)
    }

    // MARK: - A failed fetch is silence

    func testAFailedFetchIsSilenceAndKeepsWhatWasKnown() async {
        var clock = now
        var answer: Data? = Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-01T12:00:00Z"}"#.utf8)
        var asked = 0
        let update = makeUpdate(source: .projectFile, clock: { clock }) { _ in asked += 1; return answer }
        await update.checkOutsideIfDue()
        XCTAssertNotEqual(update.state, .none)
        // The next day the file cannot be had: nothing is said about it, and yesterday's answer still stands
        // (review 1, item 1: silence is no error shown, not forgetting).
        clock = now.addingTimeInterval(24 * 3600)
        answer = nil
        update.refresh(.becameActive)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2)
        XCTAssertNotEqual(update.state, .none)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2, "not again within the hour")
        clock = now.addingTimeInterval(48 * 3600)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 3, "tomorrow it asks again")
    }

    func testGarbageIsSilence() {
        XCTAssertNil(AppUpdateRules.parseProjectFile(Data("<html>404</html>".utf8)))
        XCTAssertNil(AppUpdateRules.parseProjectFile(Data(#"{"version": "0.9.22"}"#.utf8)))
        XCTAssertNil(AppUpdateRules.parseLookup(Data(#"{"resultCount": 0, "results": []}"#.utf8), bundleID: "com.trammells.hitlist"))
        XCTAssertNil(AppUpdateRules.parseProjectFile(Data(#"{"version": "0.9.22", "build": "x", "released": "2026-12-02T03:10:00Z"}"#.utf8)))
        XCTAssertNil(AppUpdateRules.parseProjectFile(Data(#"{"version": "0.9.22", "build": 37, "released": "yesterday"}"#.utf8)))
    }

    func testABuildWrittenAsTextIsStillRead() {
        XCTAssertEqual(AppUpdateRules.parseProjectFile(Data(#"{"version": "0.9.22", "build": "37", "released": "2026-12-02T03:10:00Z"}"#.utf8))?.build, 37)
        XCTAssertEqual(AppUpdateRules.parseProjectFile(Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-02T03:10:00.250Z", "notes": "x"}"#.utf8))?.build, 37,
                       "fractional seconds and extra keys are fine")
    }

    func testTheFormats() {
        let file = AppUpdateRules.parseProjectFile(Data(#"{"version": "0.9.21", "build": 36, "released": "2026-12-02T03:10:00Z"}"#.utf8))
        XCTAssertEqual(file, AppRelease(version: "0.9.21", build: 36, released: ISO8601DateFormatter().date(from: "2026-12-02T03:10:00Z")))
        let lookup = AppUpdateRules.parseLookup(Data(#"{"resultCount":1,"results":[{"kind":"mac-software","version":"1.0","bundleId":"com.trammells.hitlist","currentVersionReleaseDate":"2026-12-05T08:00:00Z"}]}"#.utf8), bundleID: "com.trammells.hitlist")
        XCTAssertEqual(lookup, AppRelease(version: "1.0", build: nil, released: ISO8601DateFormatter().date(from: "2026-12-05T08:00:00Z")))
        XCTAssertEqual(AppUpdateRules.projectFileURL.absoluteString, "https://aeronyx.github.io/HITList/version.json")
        XCTAssertEqual(AppUpdateRules.lookupURL(bundleID: "com.trammells.hitlist").absoluteString,
                       "https://itunes.apple.com/lookup?bundleId=com.trammells.hitlist&entity=macSoftware")
    }

    func testTheRequestCarriesNothingButItself() {
        let request = AppUpdateRules.request(for: AppUpdateRules.projectFileURL)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.httpBody)
        XCTAssertLessThanOrEqual(request.timeoutInterval, 15)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        let session = AppUpdateRules.sessionConfiguration
        XCTAssertNil(session.httpCookieStorage)
        XCTAssertFalse(session.httpShouldSetCookies)
        XCTAssertNil(session.urlCache)
    }

    // MARK: - Whom to ask, and never from a Debug or suffixed build

    func testADebugOrSuffixedBuildNeverAsks() {
        XCTAssertNil(AppUpdateRules.source(channel: .testFlight, isDebugBuild: true, storeSuffix: nil))
        XCTAssertNil(AppUpdateRules.source(channel: .testFlight, isDebugBuild: false, storeSuffix: "r186"))
        XCTAssertNil(AppUpdateRules.source(channel: .appStore, isDebugBuild: false, storeSuffix: "Development"))
        XCTAssertNil(AppUpdateRules.source(channel: .debug, isDebugBuild: false, storeSuffix: nil))
        XCTAssertNil(AppUpdateRules.source(channel: .xcode, isDebugBuild: false, storeSuffix: nil))
        XCTAssertNil(AppUpdateRules.source(channel: .unknown, isDebugBuild: false, storeSuffix: nil))
    }

    func testTheReceiptDecidesWhomToAsk() {
        XCTAssertEqual(AppUpdateRules.source(channel: .testFlight, isDebugBuild: false, storeSuffix: nil), .projectFile)
        XCTAssertEqual(AppUpdateRules.source(channel: .testFlight, isDebugBuild: false, storeSuffix: ""), .projectFile)
        XCTAssertEqual(AppUpdateRules.source(channel: .appStore, isDebugBuild: false, storeSuffix: nil), .appleLookup)
        // A Mac TestFlight build's receipt is `_MASReceipt/receipt`, not `sandboxReceipt` (George's 0.9.20, 2026-12-01):
        // its bytes say "ProductionSandbox", and that makes it TestFlight's.
        let macTestFlight = Data("…ProductionSandbox…".utf8)
        XCTAssertEqual(SyncEnvironment.receiptKind(contents: macTestFlight), .sandbox)
        XCTAssertEqual(SyncEnvironment.channel(isDebug: false, hasProfile: false, receipt: .sandbox), .testFlight)
        XCTAssertEqual(SyncEnvironment.channel(isDebug: false, hasProfile: false, receipt: .production), .appStore)
    }

    func testNoSourceMeansNoRequest() async {
        var asked = 0
        let update = makeUpdate(source: nil) { _ in asked += 1; return nil }
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 0)
        XCTAssertNil(defaults.string(forKey: AppUpdate.Keys.lastCheckDay), "nothing kept either")
    }

    // MARK: - Ready, from the disk

    func testTheBundleOnDiskIsReadFreshEachTime() throws {
        try writeInfo(version: "0.9.21", build: "36")
        XCTAssertEqual(AppUpdateRules.buildOnDisk(bundleURL: bundleURL), running)
        try writeInfo(version: "0.9.22", build: "37")
        XCTAssertEqual(AppUpdateRules.buildOnDisk(bundleURL: bundleURL), AppBuild(version: "0.9.22", build: 37))
        try writeInfo(version: "0.9.22", build: "x")
        XCTAssertNil(AppUpdateRules.buildOnDisk(bundleURL: bundleURL))
        XCTAssertNil(AppUpdateRules.buildOnDisk(bundleURL: folder.appending(path: "Missing.app")))
    }

    func testANewerBuildOnDiskIsReadyAndSaidOnce() throws {
        try writeInfo(version: "0.9.21", build: "36")
        let update = makeUpdate(source: nil) { _ in nil }
        update.refresh(.launch)
        XCTAssertEqual(update.state, .none)
        try writeInfo(version: "0.9.22", build: "37")
        update.refresh(.becameActive)
        XCTAssertEqual(update.state, .ready(AppBuild(version: "0.9.22", build: 37)))
        XCTAssertEqual(update.sightings.count, 1)
        XCTAssertTrue(update.sightings[0].contains("37") && update.sightings[0].contains("36"), update.sightings[0])
        update.refresh(.wake)
        XCTAssertEqual(update.sightings.count, 1, "said once per build")
        try writeInfo(version: "0.9.23", build: "38")
        update.refresh(.bundleChanged)
        XCTAssertEqual(update.sightings.count, 2)
    }

    func testTheWatchSeesTheBundleChange() throws {
        try writeInfo(version: "0.9.21", build: "36")
        let seen = expectation(description: "the watch fired")
        seen.assertForOverFulfill = false
        let watch = BundleWatch(bundleURL: bundleURL) { seen.fulfill() }
        watch.arm()
        XCTAssertGreaterThan(watch.armedCount, 0, "the sandbox lets the app watch its bundle")
        try writeInfo(version: "0.9.22", build: "37")
        wait(for: [seen], timeout: 5)
        watch.cancel()
        XCTAssertEqual(watch.armedCount, 0)
    }

    func testTheWatchKeepsWatchingAfterAReplace() throws {
        try writeInfo(version: "0.9.21", build: "36")
        var fired = 0
        let first = expectation(description: "first")
        let second = expectation(description: "second")
        let watch = BundleWatch(bundleURL: bundleURL) {
            fired += 1
            if fired == 1 { first.fulfill() } else if fired == 2 { second.fulfill() }
        }
        watch.arm()
        try writeInfo(version: "0.9.22", build: "37")
        wait(for: [first], timeout: 5)
        try writeInfo(version: "0.9.23", build: "38")
        wait(for: [second], timeout: 5)
        watch.cancel()
    }

    // MARK: - Nothing restarts over typing

    func testNothingRestartsOverTyping() {
        XCTAssertFalse(AppUpdateRules.mayRestart(cardOpen: true, presented: false))
        XCTAssertFalse(AppUpdateRules.mayRestart(cardOpen: false, presented: true))
        XCTAssertTrue(AppUpdateRules.mayRestart(cardOpen: false, presented: false))
    }

    func testUpdateAndRestartRefusesUnderAnOpenCard() throws {
        try writeInfo(version: "0.9.22", build: "37")
        var relaunched = 0
        var cardOpen = true
        let update = makeUpdate(source: nil, cardOpen: { cardOpen }, relaunch: { _ in relaunched += 1 }) { _ in nil }
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(relaunched, 0)
        XCTAssertEqual(update.problem, .typing)
        XCTAssertEqual(update.problem?.sentence(version: "0.9.22"), AppUpdateWords.typing)
        cardOpen = false
        update.restart()
        XCTAssertEqual(relaunched, 1)
        XCTAssertNil(update.problem)
    }

    func testARelaunchThatFailsSaysSo() throws {
        try writeInfo(version: "0.9.22", build: "37")
        let update = makeUpdate(source: nil, relaunch: { failed in failed() }) { _ in nil }
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(update.problem, .failed)
        XCTAssertTrue(update.problem!.sentence(version: "0.9.22").contains("0.9.22"))
    }

    func testOnlyReadyRestarts() {
        var relaunched = 0
        let update = makeUpdate(source: nil, relaunch: { _ in relaunched += 1 }) { _ in nil }
        update.restart()
        XCTAssertEqual(relaunched, 0)
    }

    func testARelaunchReopensOnlyAStoreItCanName() {
        XCTAssertTrue(AppUpdateRules.relaunchReopensStore(storeName: "HITList.store", bakedSuffix: nil))
        XCTAssertTrue(AppUpdateRules.relaunchReopensStore(storeName: "HITList-Development.store", bakedSuffix: nil))
        XCTAssertTrue(AppUpdateRules.relaunchReopensStore(storeName: "HITList-r186.store", bakedSuffix: "r186"))
        XCTAssertFalse(AppUpdateRules.relaunchReopensStore(storeName: "HITList-r186.store", bakedSuffix: nil),
                       "a launcher's side store is not reopened by the system: the restart would open another store")
    }

    // MARK: - Words

    func testWords() {
        let ready = AppUpdateState.ready(AppBuild(version: "0.9.22", build: 37))
        XCTAssertEqual(AppUpdateWords.title(ready, running: running), "HITList 0.9.22 is ready.")
        XCTAssertEqual(AppUpdateWords.button(ready), "Update and Restart")
        let out = AppUpdateState.released(AppRelease(version: "0.9.22", build: 37, released: now), .projectFile)
        XCTAssertEqual(AppUpdateWords.title(out, running: running), "HITList 0.9.22 is out.")
        XCTAssertEqual(AppUpdateWords.button(out), "Open TestFlight")
        XCTAssertEqual(AppUpdateWords.detail(out), "Update it in TestFlight; a new build can take a day to appear there.")
        XCTAssertEqual(AppUpdateWords.detail(ready), "Restart to start using it.")
        let store = AppUpdateState.released(AppRelease(version: "1.0", build: nil, released: now), .appleLookup)
        XCTAssertEqual(AppUpdateWords.button(store), "Open App Store")
        XCTAssertEqual(AppUpdateWords.detail(store), "Update it in the App Store.")
        for state in [out, store, ready] {
            XCTAssertFalse(AppUpdateWords.detail(state).contains("by itself"), "nothing about what the system installs by itself")
        }
        // The same version, a newer build (a rebuild): the build says which.
        let rebuilt = AppUpdateState.ready(AppBuild(version: "0.9.21", build: 37))
        XCTAssertEqual(AppUpdateWords.title(rebuilt, running: running), "HITList 0.9.21 (37) is ready.")
        XCTAssertNil(AppUpdateWords.button(.none))
    }

    // MARK: - Looking at it without an update (Debug arguments)

    func testDebugArguments() {
        XCTAssertEqual(AppUpdateRules.forcedState(arguments: ["x", "-appUpdateState", "ready", "-appUpdateVersion", "0.9.22"], running: running),
                       .ready(AppBuild(version: "0.9.22", build: 37)))
        XCTAssertEqual(AppUpdateRules.forcedState(arguments: ["x", "-appUpdateState", "released", "-appUpdateVersion", "0.9.22"], running: running),
                       .released(AppRelease(version: "0.9.22", build: 37, released: .distantPast), .projectFile))
        XCTAssertEqual(AppUpdateRules.forcedState(arguments: ["x", "-appUpdateState", "released", "-appUpdateSource", "appstore"], running: running),
                       .released(AppRelease(version: "0.9.22", build: 37, released: .distantPast), .appleLookup))
        XCTAssertNil(AppUpdateRules.forcedState(arguments: ["x"], running: running))
        XCTAssertEqual(AppUpdateRules.feedOverride(arguments: ["x", "-appUpdateFeed", "http://127.0.0.1:8186/version.json"]),
                       URL(string: "http://127.0.0.1:8186/version.json"))
        XCTAssertNil(AppUpdateRules.feedOverride(arguments: ["x", "-appUpdateFeed", "https://example.com/version.json"]),
                     "only a file on this Mac")
    }

    // MARK: - Helpers

    private func makeUpdate(source: AppUpdateSource?, clock: (() -> Date)? = nil, cardOpen: @escaping () -> Bool = { false },
                            relaunch: @escaping (@escaping @MainActor () -> Void) -> Void = { _ in },
                            fetch: @escaping (URL) async -> Data?) -> AppUpdate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let fixed = now
        let environment = AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: clock ?? { fixed }, calendar: calendar,
            source: source, feedURL: nil, forced: nil, fetch: fetch, cardOpen: cardOpen, somethingPresented: { false },
            relaunchReopensStore: true, relaunch: relaunch, open: { _ in true })
        return AppUpdate(environment: environment)
    }
}
#endif
