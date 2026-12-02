#if os(macOS)
import XCTest
import SwiftUI
@testable import HITList

/// Brief 186, review 1: the reviewer's failing tests (taken as written, but for the helper's shared place), the
/// supervisor's rulings, and one test for each of the reviewer's seven mutations (M1 to M7).
@MainActor
final class AppUpdateReviewTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!
    private let running = AppBuild(version: "0.9.21", build: 36)
    private var defaults: UserDefaults!
    private var suite = ""
    private var folder: URL!
    private var bundleURL: URL { folder.appending(path: "HITList.app") }
    private let file = Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-01T12:00:00Z"}"#.utf8)

    override func setUp() async throws {
        suite = "AppUpdateReviewTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appending(path: "AppUpdateReviewTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bundleURL.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func writeInfo(at bundle: URL, version: String = "0.9.22", build: String) throws {
        try FileManager.default.createDirectory(at: bundle.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleVersion": build]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: bundle.appending(path: "Contents/Info.plist"))
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func environment(source: AppUpdateSource? = .projectFile, clock: @escaping () -> Date, feedURL: URL? = nil,
                             fetch: @escaping (URL) async -> Data?) -> AppUpdate.Environment {
        AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: clock, calendar: calendar,
            source: source, feedURL: feedURL, forced: nil, fetch: fetch, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in }, open: { _ in true })
    }

    // MARK: - The reviewer's tests

    /// An installer that removes the old bundle and puts the new one in a moment later (not one atomic swap).
    func testTheWatchComesBackWhenTheBundleWasGoneForAMoment() throws {
        try writeInfo(at: bundleURL, build: "36")
        var fired = 0
        let first = expectation(description: "the bundle went away")
        let second = expectation(description: "the new bundle arrived")
        let watch = BundleWatch(bundleURL: bundleURL) {
            fired += 1
            if fired == 1 { first.fulfill() } else if fired == 2 { second.fulfill() }
        }
        watch.arm()
        try FileManager.default.removeItem(at: bundleURL)
        wait(for: [first], timeout: 5)
        let staged = folder.appending(path: "staged.app")
        try writeInfo(at: staged, build: "37")
        try FileManager.default.moveItem(at: staged, to: bundleURL)
        wait(for: [second], timeout: 3)
        XCTAssertGreaterThan(watch.armedCount, 0, "the watch is armed on the new bundle")
        XCTAssertEqual(watch.armedCount, 5, "the folder, the bundle, Contents, Info.plist and MacOS")
        watch.cancel()
    }

    /// Monday's check said 0.9.22 is out. Tuesday the Mac is opened before Wi-Fi has joined.
    func testAnOfflineMomentDoesNotHideAKnownReleaseForTheDay() async {
        var clock = now
        var answer: Data? = file
        let environment = AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { clock }, calendar: calendar,
            source: .projectFile, feedURL: nil, forced: nil, fetch: { _ in answer }, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in }, open: { _ in true })
        let update = AppUpdate(environment: environment)
        await update.checkOutsideIfDue()
        XCTAssertNotEqual(update.state, .none)
        clock = now.addingTimeInterval(24 * 3600)
        answer = nil // offline for a moment
        await update.checkOutsideIfDue()
        XCTAssertNotEqual(update.state, .none, "a failed fetch says nothing new: yesterday's answer still stands")
        answer = file
        clock = now.addingTimeInterval(25 * 3600)
        await update.checkOutsideIfDue()
        XCTAssertNotEqual(update.state, .none, "back online the same day, it may ask again")
    }

    func testTheLookupAsksForTheMacListing() {
        let query = AppUpdateRules.lookupURL(bundleID: "com.trammells.hitlist").query ?? ""
        XCTAssertTrue(query.contains("entity=macSoftware") || query.contains("entity=desktopSoftware"), query)
    }

    // MARK: - 1: only an answered check spends the day; a failure asks again an hour on, and keeps what was known

    func testAFailureAsksAgainNoSoonerThanAnHourAndAnAnswerSpendsTheDay() async {
        var clock = now
        var answer: Data? = nil
        var asked = 0
        let update = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return answer })
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertNil(defaults.string(forKey: AppUpdate.Keys.lastCheckDay), "a failed check is not the day's check")
        clock = now.addingTimeInterval(59 * 60)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1, "never sooner than an hour after the last attempt")
        clock = now.addingTimeInterval(60 * 60)
        answer = file
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2)
        XCTAssertNotEqual(update.state, .none)
        clock = now.addingTimeInterval(3 * 3600)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2, "an answered check is the day's")
    }

    func testTheHourHoldsAcrossALaunch() async {
        var asked = 0
        let first = AppUpdate(environment: environment(clock: { self.now }) { _ in asked += 1; return nil })
        await first.checkOutsideIfDue()
        let clock = now.addingTimeInterval(30 * 60)
        let second = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return nil })
        await second.checkOutsideIfDue()
        XCTAssertEqual(asked, 1, "a relaunch within the hour does not ask again")
    }

    func testAFailureKeepsTheStoredAnswerAcrossALaunch() async {
        var answer: Data? = file
        let first = AppUpdate(environment: environment(clock: { self.now }) { _ in answer })
        await first.checkOutsideIfDue()
        answer = nil
        let tomorrow = now.addingTimeInterval(24 * 3600)
        let second = AppUpdate(environment: environment(clock: { tomorrow }) { _ in answer })
        second.refresh(.launch)
        await second.checkOutsideIfDue()
        XCTAssertNotEqual(second.state, .none, "what the last good check said is kept")
    }

    // MARK: - 2: the Mac's own listing

    func testTheLookupBelievesOnlyOurMacListing() {
        let both = Data(#"""
        {"resultCount":2,"results":[
          {"kind":"software","bundleId":"com.trammells.hitlist","version":"1.0.1","currentVersionReleaseDate":"2026-12-05T08:00:00Z"},
          {"kind":"mac-software","bundleId":"com.trammells.hitlist","version":"1.0","currentVersionReleaseDate":"2026-12-04T08:00:00Z"}]}
        """#.utf8)
        XCTAssertEqual(AppUpdateRules.parseLookup(both, bundleID: "com.trammells.hitlist")?.version, "1.0")
        let iPhoneOnly = Data(#"{"resultCount":1,"results":[{"kind":"software","bundleId":"com.trammells.hitlist","version":"1.0.1"}]}"#.utf8)
        XCTAssertNil(AppUpdateRules.parseLookup(iPhoneOnly, bundleID: "com.trammells.hitlist"))
        let someoneElse = Data(#"{"resultCount":1,"results":[{"kind":"mac-software","bundleId":"com.example.other","version":"9.0"}]}"#.utf8)
        XCTAssertNil(AppUpdateRules.parseLookup(someoneElse, bundleID: "com.trammells.hitlist"))
    }

    // MARK: - 3: the Flipboard's inline cards count as typing

    func testAnOpenInlineCardIsAnOpenCard() {
        let id = UUID()
        XCTAssertFalse(OpenInlineCards.isAnyOpen)
        OpenInlineCards.set(id, open: true)
        XCTAssertTrue(OpenInlineCards.isAnyOpen)
        XCTAssertTrue(AppUpdateRules.anyCardOpen, "the refusal's question counts it")
        OpenInlineCards.set(id, open: false)
        XCTAssertFalse(OpenInlineCards.isAnyOpen)
        XCTAssertFalse(AppUpdateRules.anyCardOpen)
    }

    func testTheModifierRegistersWhileItsCardIsOpen() {
        let host = NSHostingView(rootView: Color.clear.frame(width: 10, height: 10).countsAsOpenCard(true))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(OpenInlineCards.isAnyOpen)
        host.rootView = Color.clear.frame(width: 10, height: 10).countsAsOpenCard(false)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(OpenInlineCards.isAnyOpen)
        window.contentView = nil
    }

    func testTheLiveRefusalAsksAboutInlineCards() {
        let id = UUID()
        OpenInlineCards.set(id, open: true)
        defer { OpenInlineCards.set(id, open: false) }
        XCTAssertTrue(AppUpdate.Environment.live.cardOpen())
    }

    // MARK: - 6: the problem sentence goes with its cause

    func testTheProblemIsClearedWhenTheCardOpens() throws {
        try writeInfo(at: bundleURL, build: "37")
        var cardOpen = true
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: nil, fetch: { _ in nil }, cardOpen: { cardOpen },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in }, open: { _ in true }))
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(update.shownProblem, .typing)
        cardOpen = false
        XCTAssertNil(update.shownProblem, "the card that was open is closed: the sentence is no longer true")
        cardOpen = true
        update.restart()
        update.cardOpened()
        XCTAssertNil(update.problem, "opening the dot's card starts afresh")
    }

    // MARK: - 7: Open App Store opens Updates, or the App Store when the system will not

    func testOpenAppStoreTriesTheUpdatesPageFirst() {
        var opened: [String] = []
        var urls: [URL] = []
        var urlOpens = true
        let forced = AppUpdateState.released(AppRelease(version: "1.0", build: nil, released: .distantPast), .appleLookup)
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: forced, fetch: { _ in nil }, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in },
            open: { opened.append($0); return true }, openURL: { urls.append($0); return urlOpens }))
        update.refresh(.launch)
        update.openStore()
        XCTAssertEqual(urls, [URL(string: "macappstore://showUpdatesPage")!])
        XCTAssertEqual(opened, [])
        urlOpens = false
        update.openStore()
        XCTAssertEqual(opened, [AppUpdateWords.appStoreID], "the system would not open it: the App Store by its id")
    }

    func testOpenTestFlightOpensTheAppByItsID() {
        var opened: [String] = []
        var urls: [URL] = []
        let forced = AppUpdateState.released(AppRelease(version: "0.9.22", build: 37, released: .distantPast), .projectFile)
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: forced, fetch: { _ in nil }, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in },
            open: { opened.append($0); return true }, openURL: { urls.append($0); return true }))
        update.refresh(.launch)
        update.openStore()
        XCTAssertEqual(opened, [AppUpdateWords.testFlightID])
        XCTAssertEqual(urls, [])
    }

    // MARK: - 8: SyncRecovery's relaunch for an update

    func testANewInstanceIsOneNotRunningBeforeTheRequest() {
        let ours = URL(fileURLWithPath: "/Applications/HITList.app")
        let asked = now
        func isNew(_ pid: Int32, _ url: URL?, _ launched: Date?, before: Set<Int32> = [10]) -> Bool {
            SyncRecovery.isNewInstance(pid: pid, bundleURL: url, launchDate: launched, me: 10, ourBundleURL: ours,
                                       requestedAt: asked, pidsBefore: before)
        }
        XCTAssertTrue(isNew(20, ours, asked.addingTimeInterval(0.5)))
        XCTAssertTrue(isNew(20, URL(fileURLWithPath: "/Applications/HITList.app/"), nil), "no launch date: a pid that wasn't running")
        XCTAssertFalse(isNew(10, ours, asked.addingTimeInterval(1)), "this instance")
        XCTAssertFalse(isNew(30, URL(fileURLWithPath: "/Users/x/build.noindex/Debug/HITList.app"), asked.addingTimeInterval(-600), before: [10, 30]),
                       "another copy already running (an agent's Debug build beside the real app)")
        XCTAssertTrue(isNew(31, URL(fileURLWithPath: "/Users/x/HITList.app"), asked.addingTimeInterval(1)),
                      "round 3: the path is not required (a path spelled another way must not leave two processes on one store)")
        XCTAssertFalse(isNew(40, ours, asked.addingTimeInterval(-60)), "started before the request")
        XCTAssertFalse(isNew(50, ours, asked.addingTimeInterval(1), before: [10, 50]), "running before the request")
        XCTAssertTrue(isNew(20, nil, asked.addingTimeInterval(1)), "no path known: not running before is enough")
    }

    func testTheRelaunchSaysWhy() {
        XCTAssertEqual(SyncRecovery.stuckSyncReason, "Relaunching to restart a stuck sync", "Settings → iCloud's line is as before")
        XCTAssertTrue(AppUpdate.relaunchReason.contains("newer build"))
        XCTAssertNotEqual(AppUpdate.relaunchReason, SyncRecovery.stuckSyncReason)
    }

    // MARK: - 9: never in a test host; the live flags

    func testStartDoesNothingInATestHost() {
        AppUpdate.start()
        XCTAssertNil(AppUpdate.shared)
    }

    func testTheLiveEnvironmentOfADebugBuildAsksNobody() {
        let live = AppUpdate.Environment.live
        XCTAssertNil(live.source, "a Debug build never asks")
        XCTAssertNil(live.feedURL)
        XCTAssertNil(live.forced)
        XCTAssertEqual(live.running, AppUpdate.runningBuild)
        XCTAssertEqual(live.bundleURL, Bundle.main.bundleURL)
    }

    // MARK: - 10: the answer read with care

    func testOnlyA200FromTheHostAskedWithinTheCapIsRead() throws {
        let url = AppUpdateRules.projectFileURL
        func response(_ code: Int, _ at: URL = url, length: Int = -1) -> URLResponse {
            HTTPURLResponse(url: at, statusCode: code, httpVersion: "HTTP/1.1",
                            headerFields: length >= 0 ? ["Content-Length": String(length)] : nil)!
        }
        XCTAssertEqual(AppUpdateRules.accepts(response(200), asked: url), true)
        XCTAssertEqual(AppUpdateRules.accepts(response(404), asked: url), false)
        XCTAssertEqual(AppUpdateRules.accepts(response(200, URL(string: "https://elsewhere.example/version.json")!), asked: url), false,
                       "an answer from another host is not ours")
        XCTAssertEqual(AppUpdateRules.accepts(response(200, length: 200_000), asked: url), false, "too long to be the file")
        XCTAssertEqual(AppUpdateRules.maxBody, 64 * 1024)
        XCTAssertTrue(AppUpdateRules.redirectAllowed(from: url, to: url.appending(path: "x")))
        XCTAssertFalse(AppUpdateRules.redirectAllowed(from: url, to: URL(string: "https://elsewhere.example/version.json")!))
        XCTAssertFalse(AppUpdateRules.redirectAllowed(from: url, to: URL(string: "http://aeronyx.github.io/HITList/version.json")!),
                       "nor down to plain http")
    }

    func testTheCalendarFollowsTheSystemZone() {
        XCTAssertEqual(AppUpdate.Environment.live.calendar, Calendar.autoupdatingCurrent)
    }

    // MARK: - The reviewer's seven mutations, each held

    /// M1: Update and Restart refuses under a sheet or a modal window, not only under a card.
    func testM1RestartRefusesUnderASheet() throws {
        try writeInfo(at: bundleURL, build: "37")
        var relaunched = 0
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: nil, fetch: { _ in nil }, cardOpen: { false },
            somethingPresented: { true }, relaunchReopensStore: true, relaunch: { _ in relaunched += 1 }, open: { _ in true }))
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(relaunched, 0)
        XCTAssertEqual(update.problem, .typing)
    }

    /// M2: a store the relaunch would not reopen is refused, and said.
    func testM2RestartRefusesForASideStoreItWouldNotReopen() throws {
        try writeInfo(at: bundleURL, build: "37")
        var relaunched = 0
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: nil, fetch: { _ in nil }, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: false, relaunch: { _ in relaunched += 1 }, open: { _ in true }))
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(relaunched, 0)
        XCTAssertEqual(update.problem, .sideStore)
        XCTAssertTrue(AppUpdateProblem.sideStore.sentence(version: "0.9.22").contains("side store"))
    }

    /// M3: the App Store's release is not believed in its first thirty minutes either.
    func testM3TheStoreWaitsThirtyMinutesToo() {
        let fresh = AppRelease(version: "0.9.22", build: nil, released: now.addingTimeInterval(-10 * 60))
        XCTAssertFalse(AppUpdateRules.counts(fresh, source: .appleLookup, running: running, now: now))
        XCTAssertTrue(AppUpdateRules.counts(fresh, source: .appleLookup, running: running, now: now.addingTimeInterval(25 * 60)))
    }

    /// M4: a change of state clears the last problem.
    func testM4AChangeOfStateClearsTheProblem() throws {
        try writeInfo(at: bundleURL, build: "37")
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: nil, fetch: { _ in nil }, cardOpen: { true },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in }, open: { _ in true }))
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(update.problem, .typing)
        try writeInfo(at: bundleURL, build: "38")
        update.refresh(.bundleChanged)
        XCTAssertNil(update.problem)
    }

    /// M5: a Mac without TestFlight is told so.
    func testM5AMissingTestFlightIsSaid() {
        let forced = AppUpdateState.released(AppRelease(version: "0.9.22", build: 37, released: .distantPast), .projectFile)
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: forced, fetch: { _ in nil }, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in }, open: { _ in false }))
        update.refresh(.launch)
        update.openStore()
        XCTAssertEqual(update.problem, .storeMissing(.projectFile))
        XCTAssertEqual(update.problem?.sentence(version: "0.9.22"), "TestFlight isn't on this Mac.")
    }

    /// M6: the Debug feed is asked once a launch, not at every activation.
    func testM6TheDebugFeedIsAskedOnceALaunch() async {
        var asked = 0
        let update = AppUpdate(environment: environment(clock: { self.now }, feedURL: URL(string: "http://127.0.0.1:8186/version.json")) { _ in
            asked += 1
            return self.file
        })
        await update.checkOutsideIfDue()
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
    }

    /// M7: the watch re-arms on what is at its paths after an event. When the whole Contents folder is replaced, the
    /// old descriptors watch nothing that is there any more: only a re-armed watch sees the next change inside it.
    func testM7TheWatchReArmsAfterContentsIsReplaced() throws {
        try writeInfo(at: bundleURL, build: "36")
        var fired = 0
        let first = expectation(description: "Contents replaced")
        first.assertForOverFulfill = false
        let watch = BundleWatch(bundleURL: bundleURL) {
            fired += 1
            first.fulfill()
        }
        watch.arm()
        let staged = folder.appending(path: "staged.app")
        try writeInfo(at: staged, build: "37")
        _ = try FileManager.default.replaceItemAt(bundleURL.appending(path: "Contents"), withItemAt: staged.appending(path: "Contents"))
        wait(for: [first], timeout: 5)
        // Let the replace's own events settle, then change the new Info.plist in place: no folder's entries change, so
        // only a descriptor opened on the new file (a re-armed watch) can see it.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let settled = fired
        let handle = try FileHandle(forWritingTo: bundleURL.appending(path: "Contents/Info.plist"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n".utf8))
        try handle.close()
        let deadline = Date().addingTimeInterval(3)
        while fired == settled, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertGreaterThan(fired, settled, "the change inside the new Contents is seen")
        watch.cancel()
    }
}
#endif
