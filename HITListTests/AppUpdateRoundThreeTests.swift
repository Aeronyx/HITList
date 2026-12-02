#if os(macOS)
import XCTest
import SwiftUI
import Observation
import SwiftData
@testable import HITList

/// Brief 186, round 3 (`ROUND-3.md`, the reviewer's `REVIEW-2.md`): an answer of "nothing newer" spends the day; the
/// request as it is really made, through a stub `URLProtocol` (nothing leaves this Mac); the four mutations that
/// survived (N2, N9, N12, N10); `SyncRecovery.isNewInstance` failing in the safe direction; About's row; the registry
/// observed.
@MainActor
final class AppUpdateRoundThreeTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!
    private let running = AppBuild(version: "0.9.21", build: 36)
    private var defaults: UserDefaults!
    private var suite = ""
    private var folder: URL!
    private var bundleURL: URL { folder.appending(path: "HITList.app") }

    override func setUp() async throws {
        suite = "AppUpdateRoundThreeTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appending(path: "AppUpdateRoundThreeTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bundleURL.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        StubProtocol.reset()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        StubProtocol.reset()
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

    // MARK: - 1: an answer of "nothing newer" spends the day; only no answer is asked again

    /// The reviewer's R2-1: Apple's lookup with no Mac listing is an answer.
    func testR2AnAnswerWithNoListingSpendsTheDay() async {
        var clock = now
        var asked = 0
        let empty = Data(#"{"resultCount":0,"results":[]}"#.utf8)
        let update = AppUpdate(environment: environment(source: .appleLookup, clock: { clock }) { _ in asked += 1; return empty })
        await update.checkOutsideIfDue()
        clock = now.addingTimeInterval(2 * 3600)
        await update.checkOutsideIfDue()
        clock = now.addingTimeInterval(4 * 3600)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1, "Apple said there is nothing: one request a day, not one an hour")
    }

    /// The project's file not published yet (a 404 from the host asked) is "nothing published": the day is spent, and
    /// what an earlier check said is no longer believed.
    func testANotFoundFromTheHostAskedSpendsTheDay() async {
        var clock = now
        var asked = 0
        var outcome = AppUpdateFetchOutcome.answer(Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-01T12:00:00Z"}"#.utf8))
        var env = environment(clock: { clock }) { _ in nil }
        env.outcome = { _ in asked += 1; return outcome }
        let update = AppUpdate(environment: env)
        await update.checkOutsideIfDue()
        XCTAssertNotEqual(update.state, .none)
        clock = now.addingTimeInterval(24 * 3600)
        outcome = .notFound
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2)
        XCTAssertEqual(update.state, .none, "nothing is published")
        clock = now.addingTimeInterval(27 * 3600)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2, "a 404 is an answer: the day is spent")
    }

    /// A captive portal's page (a 200 that is not the file) is no answer: kept, and asked again an hour on.
    func testACaptivePortalsPageIsNoAnswer() async {
        var clock = now
        var asked = 0
        let page = Data("<html><body>Sign in to the café's Wi-Fi</body></html>".utf8)
        let update = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return page })
        await update.checkOutsideIfDue()
        XCTAssertNil(defaults.string(forKey: AppUpdate.Keys.lastCheckDay))
        clock = now.addingTimeInterval(61 * 60)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2, "asked again an hour on")
    }

    /// The project's file naming this build (or an older one) is an answer: nothing newer, and the day is spent.
    func testTheFileNamingThisBuildSpendsTheDay() async {
        var clock = now
        var asked = 0
        let same = Data(#"{"version": "0.9.21", "build": 36, "released": "2026-12-01T12:00:00Z"}"#.utf8)
        let update = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return same })
        await update.checkOutsideIfDue()
        clock = now.addingTimeInterval(3 * 3600)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(update.state, .none)
    }

    func testWhatCountsAsAnAnswer() {
        let id = "com.trammells.hitlist"
        let file = Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-01T12:00:00Z"}"#.utf8)
        XCTAssertEqual(AppUpdateRules.interpret(.answer(file), source: .projectFile, bundleID: id),
                       .answered(AppUpdateRules.parseProjectFile(file)))
        XCTAssertEqual(AppUpdateRules.interpret(.answer(Data("<html/>".utf8)), source: .projectFile, bundleID: id), .noAnswer)
        XCTAssertEqual(AppUpdateRules.interpret(.answer(Data(#"{"resultCount":0,"results":[]}"#.utf8)), source: .appleLookup, bundleID: id),
                       .answered(nil))
        XCTAssertEqual(AppUpdateRules.interpret(.answer(Data("<html/>".utf8)), source: .appleLookup, bundleID: id), .noAnswer)
        XCTAssertEqual(AppUpdateRules.interpret(.notFound, source: .projectFile, bundleID: id), .answered(nil))
        XCTAssertEqual(AppUpdateRules.interpret(.noAnswer, source: .appleLookup, bundleID: id), .noAnswer)
    }

    // MARK: - 2: the request as it is really made (a stub URLProtocol; nothing leaves this Mac)

    private let asked = URL(string: "https://updates.stub.test/version.json")!
    private let fileBody = Data(#"{"version": "0.9.22", "build": 37, "released": "2026-12-01T12:00:00Z"}"#.utf8)

    private func configuration(resourceTimeout: TimeInterval? = nil) -> URLSessionConfiguration {
        let configuration = AppUpdateRules.sessionConfiguration
        configuration.protocolClasses = [StubProtocol.self]
        if let resourceTimeout { configuration.timeoutIntervalForResource = resourceTimeout }
        return configuration
    }

    func testThePlainAnswerIsRead() async {
        StubProtocol.routes[asked] = .respond(status: 200, headers: ["Content-Length": "\(fileBody.count)"], body: fileBody)
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(outcome, .answer(fileBody))
        let request = StubProtocol.seen.first
        XCTAssertEqual(request?.httpMethod, "GET")
        XCTAssertNil(request?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(request?.value(forHTTPHeaderField: "User-Agent"), "HITList")
    }

    func testAnAnswerWithNoLengthIsRead() async {
        StubProtocol.routes[asked] = .respond(status: 200, headers: [:], body: fileBody)
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(outcome, .answer(fileBody))
    }

    /// Holds N4: a redirect to another host is refused, and that host is never asked.
    func testARedirectToAnotherHostIsRefused() async {
        let elsewhere = URL(string: "https://elsewhere.stub.test/version.json")!
        StubProtocol.routes[asked] = .redirect(to: elsewhere)
        StubProtocol.routes[elsewhere] = .respond(status: 200, headers: [:], body: fileBody)
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(outcome, .noAnswer)
        XCTAssertFalse(StubProtocol.seen.contains { $0.url?.host == "elsewhere.stub.test" }, "the other host was never asked")
    }

    func testARedirectOnTheSameHostIsFollowed() async {
        let moved = URL(string: "https://updates.stub.test/HITList/version.json")!
        StubProtocol.routes[asked] = .redirect(to: moved)
        StubProtocol.routes[moved] = .respond(status: 200, headers: [:], body: fileBody)
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(outcome, .answer(fileBody))
    }

    /// Holds N5: a body with no length that runs past 64 KB is refused whole (not cut, which could parse as half a file).
    func testABodyOver64KBIsRefused() async {
        StubProtocol.routes[asked] = .respond(status: 200, headers: [:], body: Data(repeating: 0x20, count: 100 * 1024))
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(outcome, .noAnswer)
    }

    /// Holds N15: the answer is read only when `AppUpdateRules.accepts` it (here, its own length says it is too long).
    func testALengthOverTheCapIsRefusedBeforeReading() async {
        StubProtocol.routes[asked] = .respond(status: 200, headers: ["Content-Length": "200000"], body: fileBody)
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(outcome, .noAnswer)
    }

    func testABodyThatNeverEndsEndsAtTheTimeout() async {
        StubProtocol.routes[asked] = .stall(headers: [:], firstChunk: Data("{\"version\":".utf8))
        let start = Date()
        let outcome = await AppUpdateFetch.get(asked, configuration: configuration(resourceTimeout: 1))
        XCTAssertEqual(outcome, .noAnswer)
        XCTAssertLessThan(Date().timeIntervalSince(start), 8, "it ended at the session's timeout")
    }

    func testANotFoundAndAServerErrorAreTold() async {
        StubProtocol.routes[asked] = .respond(status: 404, headers: [:], body: Data("Not Found".utf8))
        let missing = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(missing, .notFound)
        StubProtocol.routes[asked] = .respond(status: 503, headers: [:], body: Data())
        let down = await AppUpdateFetch.get(asked, configuration: configuration())
        XCTAssertEqual(down, .noAnswer)
    }

    func testTheLiveSessionStaysEphemeral() {
        let live = AppUpdateRules.sessionConfiguration
        XCTAssertNil(live.httpCookieStorage)
        XCTAssertNil(live.urlCache)
        XCTAssertNil(live.urlCredentialStorage)
        XCTAssertFalse(live.httpShouldSetCookies)
        XCTAssertEqual(live.timeoutIntervalForResource, AppUpdateRules.timeout)
    }

    // MARK: - 3: the mutations that survived

    /// The reviewer's R2-2 (holds N2): a clock set back does not make the hour wait for ever.
    func testR2AClockSetBackDoesNotWait() async {
        var clock = now
        var asked = 0
        let update = AppUpdate(environment: environment(clock: { clock }) { _ in asked += 1; return nil })
        await update.checkOutsideIfDue()
        clock = now.addingTimeInterval(-10 * 60)
        await update.checkOutsideIfDue()
        XCTAssertEqual(asked, 2)
    }

    /// Holds N9: the live environment's relaunch says it is Update and Restart's.
    func testTheLiveRelaunchPassesItsReason() {
        var reasons: [String] = []
        let live = AppUpdate.Environment.make { reason, _ in reasons.append(reason) }
        live.relaunch {}
        XCTAssertEqual(reasons, [AppUpdate.relaunchReason])
    }

    /// The reviewer's R2-3 (holds N10): a card's "open" does not outlive its view.
    func testR2TheRegistryForgetsAViewThatIsGone() {
        let host = NSHostingView(rootView: AnyView(Color.clear.frame(width: 10, height: 10).countsAsOpenCard(true)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(OpenInlineCards.isAnyOpen)
        host.rootView = AnyView(Color.clear.frame(width: 10, height: 10))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(OpenInlineCards.isAnyOpen, "the view with the card is gone")
        window.contentView = nil
    }

    /// Holds N12: the Flipboard's own line. The board is shown (empty, so its first cell is the "Add switch" tile) and
    /// clicked where that tile is, as a person would, until its card opens; then the registry is asked.
    func testTheFlipboardsOpenCardIsCounted() throws {
        let container = ModelContainerFactory.preview()
        // The board's queries may hear a save for a turn after their view goes: their container is kept for the rest
        // of the run, so no later test's save reaches a container that is gone (it trapped the host once).
        Self.keptContainers.append(container)
        // Borderless, so AppKit never pulls it back onto a display.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: FlipboardView(selectedTask: .constant(nil)).environment(PopoutController()).modelContainer(container))
        window.contentView = host
        // Ordered in, but far off every display: nothing shows on the Mac's screen, and the window takes clicks.
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        spin()
        XCTAssertFalse(OpenInlineCards.isAnyOpen)
        let height = window.contentView!.bounds.height
        var clicked: CGPoint?
        search: for y in stride(from: CGFloat(30), through: 400, by: 20) {
            for x in [CGFloat(60), 110] {
                let point = CGPoint(x: x, y: height - y)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        window.sendEvent(event)
                    }
                }
                spin(for: 0.15)
                if OpenInlineCards.isAnyOpen { clicked = point; break search }
            }
        }
        XCTAssertNotNil(clicked, "the switch card opened from the Add switch tile and is counted")
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        spin(for: 0.2)
        XCTAssertFalse(OpenInlineCards.isAnyOpen, "gone with its board")
    }

    private static var keptContainers: [ModelContainer] = []

    private func spin(for seconds: TimeInterval = 0.6) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: - 4: a new instance is one not running before the request; the path is not required

    func testANewInstanceFromAnotherPathStillCounts() {
        let ours = URL(fileURLWithPath: "/Applications/HITList.app")
        XCTAssertTrue(SyncRecovery.isNewInstance(pid: 20, bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/HITList.app"),
                                                 launchDate: now.addingTimeInterval(1), me: 10, ourBundleURL: ours,
                                                 requestedAt: now, pidsBefore: [10]),
                      "a path spelled another way must not leave two processes on one store")
        XCTAssertTrue(SyncRecovery.isNewInstance(pid: 20, bundleURL: nil, launchDate: nil, me: 10, ourBundleURL: ours,
                                                 requestedAt: now, pidsBefore: [10]))
        XCTAssertFalse(SyncRecovery.isNewInstance(pid: 30, bundleURL: URL(fileURLWithPath: "/Users/x/build.noindex/Debug/HITList.app"),
                                                  launchDate: now.addingTimeInterval(-600), me: 10, ourBundleURL: ours,
                                                  requestedAt: now, pidsBefore: [10, 30]),
                       "an agent's Debug app already running is not new")
        XCTAssertTrue(SyncRecovery.pathDiffers(URL(fileURLWithPath: "/Users/x/HITList.app"), from: ours))
        XCTAssertFalse(SyncRecovery.pathDiffers(URL(fileURLWithPath: "/Applications/HITList.app/"), from: ours))
    }

    // MARK: - 5: About's row clears the problem sentence when it appears

    func testAboutsRowClearsTheProblemWhenItAppears() throws {
        let plist: [String: Any] = ["CFBundleShortVersionString": "0.9.22", "CFBundleVersion": "37"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: bundleURL.appending(path: "Contents/Info.plist"))
        let update = AppUpdate(environment: AppUpdate.Environment(
            running: running, bundleURL: bundleURL, defaults: defaults, now: { self.now }, calendar: calendar,
            source: nil, feedURL: nil, forced: nil, fetch: { _ in nil }, cardOpen: { false },
            somethingPresented: { false }, relaunchReopensStore: true, relaunch: { failed in failed() }, open: { _ in true }))
        update.refresh(.launch)
        update.restart()
        XCTAssertEqual(update.problem, .failed)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AppUpdateLiveRow(update: update))
        window.contentView?.layoutSubtreeIfNeeded()
        spin(for: 0.3)
        XCTAssertNil(update.problem, "About shows the row afresh")
        window.contentView = nil
    }

    // MARK: - 6: the registry is observed

    func testTheRegistryIsObserved() {
        var told = false
        withObservationTracking { _ = OpenInlineCards.isAnyOpen } onChange: { told = true }
        let id = UUID()
        OpenInlineCards.set(id, open: true)
        XCTAssertTrue(told, "a view reading it redraws when a card opens")
        told = false
        withObservationTracking { _ = OpenInlineCards.isAnyOpen } onChange: { told = true }
        OpenInlineCards.set(id, open: false)
        XCTAssertTrue(told, "and when it closes")
    }
}

/// Answers the update check's requests from a table, in this process: nothing leaves this Mac.
final class StubProtocol: URLProtocol {
    enum Route {
        case respond(status: Int, headers: [String: String], body: Data)
        case redirect(to: URL)
        case stall(headers: [String: String], firstChunk: Data)
    }

    nonisolated(unsafe) static var routes: [URL: Route] = [:]
    nonisolated(unsafe) static var seen: [URLRequest] = []

    static func reset() {
        routes = [:]
        seen = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.append(request)
        guard let url = request.url, let route = Self.routes[url] else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        switch route {
        case .respond(let status, let headers, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let target):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        case .stall(let headers, let chunk):
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: chunk)
        }
    }

    override func stopLoading() {}
}
#endif
