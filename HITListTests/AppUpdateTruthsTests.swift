#if os(macOS)
import XCTest
import SwiftUI
import Observation
import HITListCore
@testable import HITList

/// Brief 197: the review a day after 0.9.21 shipped (`round-39/reviews-1.0/update-dot.md`, F3 to F7). Update and
/// Restart never relaunches over the Todoist cards or a running import; a stored answer is believed only from the source
/// that gave it; an answered check does not hold back the next day's first; the request carries exactly the headers
/// meant; a sighting found by a check's end says so. Nothing here leaves this Mac (the stub `URLProtocol`).
@MainActor
final class AppUpdateTruthsTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!
    private let running = AppBuild(version: "0.9.21", build: 36)
    private var defaults: UserDefaults!
    private var suite = ""
    private var folder: URL!
    private var bundleURL: URL { folder.appending(path: "HITList.app") }
    private let file = Data(#"{"version": "0.9.30", "build": 40, "released": "2026-12-01T12:00:00Z"}"#.utf8)
    private let emptyLookup = Data(#"{"resultCount":0,"results":[]}"#.utf8)

    override func setUp() async throws {
        suite = "AppUpdateTruthsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appending(path: "AppUpdateTruthsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bundleURL.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        StubProtocol.reset()
        OpenInlineCards.reset()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        StubProtocol.reset()
        OpenInlineCards.reset() // a failure part-way never leaves "open" for later tests
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func environment(source: AppUpdateSource? = .projectFile, clock: @escaping () -> Date,
                             fetch: @escaping (URL) async -> Data?) -> AppUpdate.Environment {
        AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: clock, calendar: calendar,
            source: source, feedURL: nil, forced: nil, fetch: fetch, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in }, open: { _ in true })
    }

    private func spin(for seconds: TimeInterval = 0.4) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: - 1 (F3): the Todoist cards and a running import hold a restart

    private struct NoReader: TodoistAccountReading {
        func readAccount(token: String) async throws -> TodoistAccount { throw CancellationError() }
    }

    /// Harmless closures and files in this test's own folder: nothing reaches the app's backups or reminders.
    private func todoistModel() -> TodoistImportModel {
        TodoistImportModel(receiptURL: folder.appending(path: "receipts.json"), ledgerURL: folder.appending(path: "ids.json"),
                           reader: NoReader(), backup: { _ in }, reschedule: { _ in }, isInMemory: { false })
    }

    /// What the Data page's line asks: the token's card open, a preview shown, a read or an import running.
    func testWhatTheTodoistCardsHold() {
        let model = todoistModel()
        XCTAssertFalse(model.wouldLoseOnRestart, "nothing open")
        model.showToken = true
        XCTAssertTrue(model.wouldLoseOnRestart, "the token's card (a pasted token is lost by a relaunch)")
        model.showToken = false
        model.plan = TodoistPlan()
        model.phase = .preview
        XCTAssertTrue(model.wouldLoseOnRestart, "the import's preview")
        model.plan = nil
        model.phase = .connecting
        XCTAssertTrue(model.wouldLoseOnRestart, "a read of the account")
        model.phase = .importing(done: 3, of: 10)
        XCTAssertTrue(model.wouldLoseOnRestart, "an import between batches")
        model.phase = .idle
        XCTAssertFalse(model.wouldLoseOnRestart)
    }

    /// A held model is an open card while its own question says so, and not once it is gone.
    func testAHeldModelIsAnOpenCardWhileItHolds() {
        var model: TodoistImportModel? = todoistModel()
        OpenInlineCards.hold(model!) { $0.wouldLoseOnRestart }
        XCTAssertFalse(OpenInlineCards.isAnyOpen)
        model!.showToken = true
        XCTAssertTrue(OpenInlineCards.isAnyOpen)
        XCTAssertTrue(AppUpdateRules.anyCardOpen, "the refusal's question counts it")
        XCTAssertTrue(AppUpdate.Environment.live.cardOpen(), "and so does the live one")
        model!.showToken = false
        XCTAssertFalse(OpenInlineCards.isAnyOpen)
        model!.phase = .importing(done: 0, of: 5)
        XCTAssertTrue(OpenInlineCards.isAnyOpen)
        model = nil
        XCTAssertFalse(OpenInlineCards.isAnyOpen, "a model that is gone holds nothing")
    }

    /// Restart refuses while the token's card is open, and says why; closing it lets the restart through.
    func testRestartRefusesOverTheTokensCard() throws {
        let plist: [String: Any] = ["CFBundleShortVersionString": "0.9.22", "CFBundleVersion": "37"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: bundleURL.appending(path: "Contents/Info.plist"))
        let model = todoistModel()
        OpenInlineCards.hold(model) { $0.wouldLoseOnRestart }
        var relaunched = 0
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: nil, fetch: { _ in nil }, cardOpen: { AppUpdateRules.anyCardOpen },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { _ in relaunched += 1 }, open: { _ in true }))
        update.refresh(.launch)
        model.showToken = true
        update.restart()
        XCTAssertEqual(relaunched, 0)
        XCTAssertEqual(update.problem, .typing)
        XCTAssertEqual(update.shownProblem?.sentence(version: "0.9.22"),
                       "Close the open card, or let the import finish, first: HITList doesn't restart over unsaved work.",
                       "true whether a card or a running import holds it")
        model.showToken = false
        XCTAssertNil(update.shownProblem, "the card closed: the sentence goes")
        update.restart()
        XCTAssertEqual(relaunched, 1)
    }

    /// The page goes (another Settings section) while the import runs: the import still holds the restart, and lets go
    /// when it ends. Its page's line is the modifier, hosted here as the Data page hosts it.
    func testARunningImportOutlivesItsPage() {
        let model = todoistModel()
        model.phase = .importing(done: 0, of: 5)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnyView(Color.clear.frame(width: 10, height: 10)
            .countsAsOpenCard(while: model) { $0.wouldLoseOnRestart }))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        spin()
        XCTAssertTrue(OpenInlineCards.isAnyOpen)
        host.rootView = AnyView(Color.clear.frame(width: 10, height: 10))
        host.layoutSubtreeIfNeeded()
        spin()
        XCTAssertTrue(OpenInlineCards.isAnyOpen, "the page went; the import runs on")
        model.phase = .idle
        XCTAssertFalse(OpenInlineCards.isAnyOpen, "the import ended")
        window.contentView = nil
        window.close()
    }

    /// The dot's card reads the question in its body: it redraws when the token's card opens.
    func testAHeldModelIsObserved() {
        let model = todoistModel()
        OpenInlineCards.hold(model) { $0.wouldLoseOnRestart }
        var told = false
        withObservationTracking { _ = OpenInlineCards.isAnyOpen } onChange: { told = true }
        model.showToken = true
        XCTAssertTrue(told)
    }

    // MARK: - 2 (F4): a stored answer is believed only from the source that gave it

    /// A Mac moves from the TestFlight build to the App Store build (one app group) on a day the TestFlight build had
    /// its check: the project's file is not read as an App Store version, and the App Store is asked that day.
    func testAStoredReleaseIsNotReadAsAnotherSourcesAnswer() async {
        let testFlight = AppUpdate(environment: environment(source: .projectFile, clock: { self.now }) { _ in self.file })
        await testFlight.checkOutsideIfDue()
        guard case .released(let release, .projectFile) = testFlight.state else { return XCTFail("\(testFlight.state)") }
        XCTAssertEqual(release.version, "0.9.30")

        var asked = 0
        let later = now.addingTimeInterval(2 * 3600)
        let appStore = AppUpdate(environment: environment(source: .appleLookup, clock: { later }) { _ in
            asked += 1
            return self.emptyLookup
        })
        appStore.refresh(.launch)
        XCTAssertEqual(appStore.state, .none, "TestFlight's file is not an App Store version")
        await appStore.checkOutsideIfDue()
        XCTAssertEqual(asked, 1, "the day's check was the file's: the App Store is asked the same day")
        XCTAssertEqual(appStore.state, .none)

        // And back: the same source reads what it kept.
        let again = AppUpdate(environment: environment(source: .appleLookup, clock: { later }) { _ in asked += 1; return nil })
        await again.checkOutsideIfDue()
        XCTAssertEqual(asked, 1, "the App Store's own answer spends its day")
    }

    /// What 0.9.21 kept has no source: it is not believed, and the day is asked again (one request, once).
    func testWhatWasKeptWithNoSourceIsAskedAgain() async throws {
        defaults.set(AppUpdateRules.dayKey(now, calendar: calendar), forKey: AppUpdate.Keys.lastCheckDay)
        defaults.set(try JSONEncoder().encode(AppRelease(version: "0.9.30", build: 40, released: now.addingTimeInterval(-86_400))),
                     forKey: AppUpdate.Keys.lastRelease)
        var asked = 0
        let update = AppUpdate(environment: environment(source: .appleLookup, clock: { self.now }) { _ in
            asked += 1
            return self.emptyLookup
        })
        update.refresh(.launch)
        XCTAssertEqual(update.state, .none)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(defaults.string(forKey: AppUpdate.Keys.lastSource), AppUpdateSource.appleLookup.rawValue)
    }

    // MARK: - 3 (F5): an answered check does not hold back the next day's first

    func testAnAnswerAt2340DoesNotDelayTheFirstCheckAt0020() async {
        // 23:40 in New York.
        let evening = ISO8601DateFormatter().date(from: "2026-12-03T04:40:00Z")!
        var clock = evening
        var asked = 0
        let update = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return self.file })
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertNil(defaults.object(forKey: AppUpdate.Keys.lastAttempt), "an answer leaves no hour to wait")
        clock = evening.addingTimeInterval(40 * 60) // 00:20 the next day
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2, "the next day's first check is not held back by last night's answer")
    }

    /// The hour still holds after no answer, across midnight too.
    func testNoAnswerAt2340StillWaitsTheHour() async {
        let evening = ISO8601DateFormatter().date(from: "2026-12-03T04:40:00Z")!
        var clock = evening
        var asked = 0
        let update = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return nil })
        await update.checkOutsideIfDue()
        clock = evening.addingTimeInterval(40 * 60)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1, "no answer: an hour on, whatever the day")
        clock = evening.addingTimeInterval(60 * 60)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2)
    }

    // MARK: - 4 (F6): the request carries exactly the headers meant

    private let asked = URL(string: "https://updates.stub.test/version.json")!

    /// The two headers set: the app's plain name, and a fixed language in place of the person's own list (which the
    /// system adds by itself when none is set).
    static let meantHeaders = ["User-Agent": "HITList", "Accept-Language": "en"]

    func testTheRequestCarriesExactlyTheHeadersMeant() async {
        XCTAssertEqual(AppUpdateRules.request(for: asked).allHTTPHeaderFields, Self.meantHeaders)
        StubProtocol.routes[asked] = .respond(status: 200, headers: [:], body: file)
        let configuration = AppUpdateRules.sessionConfiguration
        configuration.protocolClasses = [StubProtocol.self]
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration)
        XCTAssertEqual(outcome, .answer(file))
        XCTAssertEqual(StubProtocol.seen.count, 1)
        XCTAssertEqual(StubProtocol.seen.first?.allHTTPHeaderFields, Self.meantHeaders, "what the app set (the stub sits above the system's own headers)")
        XCTAssertNil(configuration.httpAdditionalHeaders, "the session adds none of its own")
    }

    // MARK: - 5 (F7): a sighting found by a check's end names that moment

    func testASightingFoundByACheckSaysSo() async throws {
        let info = bundleURL.appending(path: "Contents/Info.plist")
        let update = AppUpdate(environment: environment(clock: { self.now }) { _ in
            // The system puts the new build on disk while the request is out.
            let plist: [String: Any] = ["CFBundleShortVersionString": "0.9.22", "CFBundleVersion": "37"]
            try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: info)
            return self.file
        })
        update.refresh(.launch)
        XCTAssertTrue(update.sightings.isEmpty)
        await update.checkOutsideIfDue()
        XCTAssertEqual(update.sightings.count, 1)
        XCTAssertFalse(update.sightings[0].contains("became active"), update.sightings[0])
        XCTAssertTrue(update.sightings[0].hasSuffix("when the update check ended"), update.sightings[0])
    }
}
#endif
