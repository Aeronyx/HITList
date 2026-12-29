import XCTest
import SwiftData
import HITListCore
@testable import HITList

// Brief 188: completed tasks from Todoist's completed listing, through the reviewed path. Every file goes to a temporary
// folder and every closure the model takes is harmless: on the Mac the test host is the real app.

// MARK: - The read (rules 2 and 3), against a stubbed URLProtocol

final class TodoistCompletedReadTests: XCTestCase {
    static let token = "0123456789abcdef0123456789abcdef-test-token"
    let now = Date(timeIntervalSince1970: 1_796_223_600) // 2026-12-02 15:00 UTC

    override func setUp() { StubTodoist.reset() }
    override func tearDown() { StubTodoist.reset() }

    private func client(_ lines: LogLines) -> TodoistAPIClient {
        TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { lines.append($0) })
    }

    /// An account that began `days` ago, with a team workspace's project when `workspace` is given.
    private func account(days: Double, workspace: String? = nil) -> TodoistAccount {
        var account = TodoistAccount()
        account.user = .init(id: "u1", inboxProjectID: "inbox", joinedAt: now.addingTimeInterval(-days * 86_400))
        account.projects = [.init(id: "inbox", name: "Inbox", isInbox: true), .init(id: "work", name: "Work")]
        if let workspace { account.projects.append(.init(id: "team", name: "Team", workspaceID: workspace)) }
        return account
    }

    static func entry(_ id: String, at moment: String, project: String = "work") -> String {
        #"{"id":"\#(id)","project_id":"\#(project)","content":"Done \#(id)","checked":true,"completed_at":"\#(moment)"}"#
    }

    static func page(_ entries: [String], next: String? = nil) -> Data {
        // In typed steps: GitHub's older compiler gives up on it as one expression.
        let items: String = entries.joined(separator: ",")
        let cursor: String = next.map { "\"\($0)\"" } ?? "null"
        return Data("{\"items\":[\(items)],\"next_cursor\":\(cursor)}".utf8)
    }

    static func query(_ request: URLRequest) -> [String: String] {
        var out: [String: String] = [:]
        for item in URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] { out[item.name] = item.value }
        return out
    }

    private final class Counts: @unchecked Sendable {
        var seen: [Int] = []
    }

    // Rule 2: the documented listing, window by window and page by page, the token in the header only.
    func testRule2_TheListingIsReadWindowByWindowAndPageByPageWithTheTokenInTheHeaderOnly() async throws {
        StubTodoist.answer = { request in
            let q = Self.query(request)
            // The newest window holds two pages; the rest are empty.
            guard q["until"] == "2026-12-03T15:00:00Z", q["workspace_id"] == nil else {
                return (200, Self.page([]))
            }
            if q["cursor"] == "first.page" { return (200, Self.page([Self.entry("c", at: "2026-11-20T10:00:00Z")])) }
            return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z"), Self.entry("b", at: "2026-11-30T10:00:00.5Z")], next: "first.page"))
        }
        let lines = LogLines()
        let counts = Counts()
        let listing = await client(lines).readCompleted(token: Self.token, account: account(days: 200, workspace: "4242"), now: now) { progress in
            if case .read(let n) = progress { counts.seen.append(n) }
        }
        XCTAssertNil(listing.stop, "read to the account's first day")
        XCTAssertEqual(listing.entries.map(\.item.id), ["a", "b", "c"])
        XCTAssertEqual(counts.seen.last, 3)
        XCTAssertEqual(counts.seen, counts.seen.sorted(), "how far, only ever forward")

        let requests = StubTodoist.requests
        // 201 days in windows of 89: three windows, the first with two pages; then the workspace's three.
        XCTAssertEqual(requests.count, 7)
        var untilBefore: String?
        for (n, request) in requests.enumerated() {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertEqual(request.url?.host, "api.todoist.com")
            XCTAssertEqual(request.url?.path, "/api/v1/tasks/completed/by_completion_date")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(Self.token)")
            XCTAssertFalse(request.url!.absoluteString.contains(Self.token), "never in an address")
            XCTAssertNil(request.httpBody, "a read: nothing is sent")
            let q = Self.query(request)
            XCTAssertEqual(q["limit"], "200")
            if n == 1 {
                XCTAssertEqual(q["cursor"], "first.page")
                XCTAssertEqual(q["since"], Self.query(requests[0])["since"], "a cursor goes with the same parameters")
                continue
            }
            if n == 4 { untilBefore = nil }
            if let untilBefore { XCTAssertEqual(q["until"], untilBefore, "windows meet: no gap, no overlap") }
            untilBefore = q["since"]
        }
        XCTAssertEqual(Self.query(requests[0])["until"], "2026-12-03T15:00:00Z", "the first window ends a day ahead (API review 7)")
        XCTAssertEqual(requests[4...].map { Self.query($0)["workspace_id"] }, ["4242", "4242", "4242"], "then the team workspace")
        XCTAssertNil(Self.query(requests[0])["workspace_id"])
        XCTAssertFalse(lines.all.contains { $0.contains(Self.token) }, "the token is in no log line")
        XCTAssertTrue(lines.all.contains { $0.hasPrefix("Todoist read (completed): 3 read in 7 requests") }, "\(lines.all)")
    }

    // Rule 3: a short wait is waited, a long one (or one not said) stops with what was read.
    func testRule3_AShortWaitIsWaitedAndALongOneStopsWithWhatWasRead() async throws {
        let calls = Counts()
        StubTodoist.headers = { request in
            switch StubTodoist.requests.count {
            case 2: ["Retry-After": "1"]
            case 4: ["Retry-After": "3600"]
            default: [:]
            }
        }
        StubTodoist.answer = { request in
            calls.seen.append(StubTodoist.requests.count)
            switch StubTodoist.requests.count {
            case 1: return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")]))
            case 2: return (429, Data(#"{"error":"Too many requests"}"#.utf8))
            case 3: return (200, Self.page([Self.entry("b", at: "2026-08-01T10:00:00Z")]))
            default: return (429, Data())
            }
        }
        let started = Date()
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 400), now: now) { _ in }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 1, "it waited as told")
        XCTAssertEqual(listing.entries.map(\.item.id), ["a", "b"], "what was read before it stopped stays")
        XCTAssertEqual(listing.stop, .toldToWait)
        XCTAssertEqual(StubTodoist.requests.count, 4)

        // Told to wait without saying how long: it stops.
        StubTodoist.reset()
        StubTodoist.answer = { _ in (429, Data()) }
        let unsaid = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 400), now: now) { _ in }
        XCTAssertEqual(unsaid.stop, .toldToWait)
        XCTAssertEqual(StubTodoist.requests.count, 1)
    }

    func testRule3_NeverMoreThanFiveWaitsInOneRead() async throws {
        StubTodoist.headers = { _ in ["Retry-After": "0"] }
        StubTodoist.answer = { _ in (429, Data()) }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 10), now: now) { _ in }
        XCTAssertEqual(listing.stop, .toldToWait)
        XCTAssertEqual(StubTodoist.requests.count, TodoistCompleted.mostWaits + 1)
    }

    // Rule 2: a failure part way keeps what was read and says why, in a few plain words.
    func testRule2_AFailurePartWayKeepsWhatWasReadAndSaysWhy() async throws {
        StubTodoist.answer = { _ in
            StubTodoist.requests.count == 1 ? (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")])) : (503, Data("down".utf8))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 400), now: now) { _ in }
        XCTAssertEqual(listing.entries.map(\.item.id), ["a"])
        XCTAssertEqual(listing.stop, .failed("Todoist had a problem answering"))

        StubTodoist.reset()
        StubTodoist.answer = { _ in (200, Data("<html>Captive portal</html>".utf8)) }
        let odd = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 400), now: now) { _ in }
        XCTAssertEqual(odd.stop, .refused("an answer did not come from Todoist as expected"), "it would come so again: no promise")

        StubTodoist.reset()
        StubTodoist.failure = URLError(.notConnectedToInternet)
        let offline = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 400), now: now) { _ in }
        XCTAssertEqual(offline.stop, .failed("HITList could not reach Todoist"))

        let noToken = await client(LogLines()).readCompleted(token: "a b", account: account(days: 400), now: now) { _ in }
        XCTAssertEqual(noToken.stop, .refused("Todoist did not accept the token"))
    }

    // Rule 2: Cancel stops it at once.
    func testRule2_CancelStopsTheReadAtOnceAndKeepsWhatItRead() async throws {
        StubTodoist.answer = { _ in (200, Self.page([Self.entry("x\(StubTodoist.requests.count)", at: "2026-12-01T10:00:00Z")], next: "more.pages")) }
        final class Box: @unchecked Sendable { var task: Task<TodoistCompletedListing, Never>? }
        let box = Box()
        let client = client(LogLines())
        let account = account(days: 4_000)
        let now = now
        box.task = Task {
            await client.readCompleted(token: Self.token, account: account, now: now) { progress in
                if progress == .read(3) { box.task?.cancel() }
            }
        }
        let listing = await box.task!.value
        XCTAssertEqual(listing.stop, .cancelled)
        XCTAssertEqual(listing.count, 3)
        XCTAssertEqual(StubTodoist.requests.count, 3, "no request after Cancel")
    }

    // Rule 15, and a cursor that loops: a cursor served twice ends its window.
    func testRule15_ACursorServedAgainEndsItsWindowAndAnEntryServedTwiceIsOne() async throws {
        StubTodoist.answer = { request in
            Self.query(request)["until"] == "2026-12-03T15:00:00Z"
                ? (200, Self.page([Self.entry("same", at: "2026-12-01T10:00:00Z")], next: "same.cursor")) : (200, Self.page([]))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30), now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.entries.map(\.item.id), ["same"])
        XCTAssertEqual(listing.servedTwice, 1)
        XCTAssertEqual(StubTodoist.requests.count, 2, "the cursor came back: that window ends")
        XCTAssertEqual(listing.windowsCut, 1, "and the preview says it is partial (API review 5)")
    }

    // Rule 22: the fixture's stand-in serves the bundled listing in windows and pages, inside the app.
    func testRule22_TheFixtureServesTheCompletedListing() async throws {
        let client = FixtureURLProtocol.client
        let account = try await client.readAccount(token: "fixture")
        XCTAssertNotNil(account.user?.joinedAt)
        let listing = await client.readCompleted(token: "fixture", account: account, now: Date()) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.count, 24, "25 entries, one that will not decode")
        XCTAssertEqual(listing.unread, 1)
        XCTAssertGreaterThan(listing.servedTwice, 0, "a page boundary served twice")
        XCTAssertEqual(listing.entries.filter { $0.item.id == "h-01" }.count, 5, "a repeating task's five completions")
        XCTAssertTrue(listing.entries.contains { $0.item.id == "c-launch" }, "a team workspace's, from its own read")
        XCTAssertTrue(listing.entries.contains { !$0.item.checked }, "one written as the documentation's example is: checked false")
        XCTAssertEqual(listing.entries.first { $0.item.id == "c-sam" }?.completedByUID, "u2", "someone else's completion")
    }

    // MARK: The API review (round 39), the client's part

    /// Finding 3: a span Todoist refuses is read again in halves.
    func testAPIReview3_ARefusedSpanIsReadAgainInHalves() async throws {
        StubTodoist.answer = { request in
            let q = Self.query(request)
            guard let since = q["since"].flatMap(TodoistCompleted.moment), let until = q["until"].flatMap(TodoistCompleted.moment) else {
                return (400, Data())
            }
            if until.timeIntervalSince(since) > 50 * 86_400 {
                return (400, Data(#"{"error":"Invalid argument value","error_code":20,"error_extra":{"argument":"until"},"http_code":400}"#.utf8))
            }
            return (200, Self.page([Self.entry("e-\(q["since"]!)", at: TodoistCompleted.queryText(since.addingTimeInterval(60)))]))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 100), now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.count, 3, "the refused span's two halves, then the short one")
        // Its refusal names `until` on a span ending in the future: first asked again ending ten minutes ago (refused too: still
        // wider than 50 days), then halved.
        XCTAssertEqual(StubTodoist.requests.count, 5)
    }

    /// Finding 3: a refused cursor starts its span again without one, once (pagination.md's remedy).
    func testAPIReview3_ARefusedCursorStartsTheSpanAgainOnce() async throws {
        StubTodoist.answer = { request in
            let q = Self.query(request)
            switch (StubTodoist.requests.count, q["cursor"]) {
            case (1, nil): return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")], next: "c.1"))
            case (2, "c.1"): return (400, Data(#"{"error_tag":"INVALID_ARGUMENT_VALUE","error_extra":{"argument":"cursor"},"http_code":400}"#.utf8))
            case (3, nil): return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")], next: "c.2"))
            case (4, "c.2"): return (200, Self.page([Self.entry("b", at: "2026-11-30T10:00:00Z")]))
            default: return (200, Self.page([]))
            }
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30), now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.entries.map(\.item.id), ["a", "b"])
        XCTAssertEqual(listing.servedTwice, 1)
    }

    /// Finding 3: a refusal that stays is said for what it is, and promises nothing for later.
    func testAPIReview3_ARefusalThatStaysIsSaidAndPromisesNothing() async throws {
        StubTodoist.answer = { _ in (400, Data(#"{"error":"Invalid request"}"#.utf8)) }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30), now: now) { _ in }
        XCTAssertEqual(listing.stop, .refused("Todoist refused the request for completed tasks"))
        XCTAssertFalse(listing.stop?.laterBringsRest ?? true)
        XCTAssertEqual(StubTodoist.requests.count, 3, "the span, its first half, that half's first half")
    }

    /// Finding 6: a team workspace Todoist refuses is skipped and counted; the rest is read.
    func testAPIReview6_ARefusedWorkspaceIsSkippedNotTheWholeRead() async throws {
        StubTodoist.answer = { request in
            Self.query(request)["workspace_id"] != nil ? (403, Data()) : (200, Self.page([Self.entry("mine", at: "2026-12-01T10:00:00Z")]))
        }
        var account = account(days: 30, workspace: "4242")
        account.workspaceIDs = ["77", "4242"]
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account, now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.entries.map(\.item.id), ["mine"])
        XCTAssertEqual(listing.workspacesSkipped, 2, "each workspace he is in, from the account's own list and its projects")
        XCTAssertEqual(Set(StubTodoist.requests.compactMap { Self.query($0)["workspace_id"] }), ["77", "4242"])
    }

    /// Finding 4: a listing that never ends meets a ceiling on requests, not only on entries.
    func testAPIReview4_AListingThatNeverEndsMeetsTheRequestCeiling() async throws {
        StubTodoist.answer = { _ in
            let n = StubTodoist.requests.count
            return (200, Self.page([Self.entry("n\(n)", at: "2026-12-01T10:00:00Z")], next: "more.p\(n)"))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30), now: now) { _ in }
        XCTAssertEqual(listing.stop, .requestCeiling)
        XCTAssertLessThan(StubTodoist.requests.count, 400)
        XCTAssertFalse(listing.stop?.laterBringsRest ?? true)
    }

    /// Finding 9: a server's trouble that says how long to wait is waited, as a 429 is.
    func testAPIReview9_AServersTroubleWithRetryAfterIsWaited() async throws {
        StubTodoist.answer = { _ in
            StubTodoist.requests.count == 1 ? (503, Data(#"{"error_extra":{"retry_after":1}}"#.utf8))
                : (200, Self.page([Self.entry("late", at: "2026-12-01T10:00:00Z")]))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30), now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.entries.map(\.item.id), ["late"])
    }

    // MARK: The API review's second reading (round 39)

    /// A: a `until` in the future that Todoist refuses is asked again ending ten minutes ago (API review 3), before
    /// any halving.
    func testAPIReview2A_ARefusedFutureEndIsAskedAgainEndingNow() async throws {
        StubTodoist.answer = { request in
            guard let until = Self.query(request)["until"].flatMap(TodoistCompleted.moment) else { return (400, Data()) }
            if until > Date(timeIntervalSince1970: 1_796_223_600) {
                return (400, Data(#"{"error_tag":"INVALID_ARGUMENT_VALUE","error_extra":{"argument":"until"},"http_code":400}"#.utf8))
            }
            return (200, Self.page([Self.entry("u\(StubTodoist.requests.count)", at: "2026-12-01T10:00:00Z")]))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 100), now: now) { _ in }
        XCTAssertNil(listing.stop, "his read does not stop at its first request")
        let untils = StubTodoist.requests.map { Self.query($0)["until"] ?? "" }
        XCTAssertEqual(Array(untils.prefix(2)), ["2026-12-03T15:00:00Z", "2026-12-02T14:50:00Z"], "the same span, ending ten minutes ago (API review 3)")
        XCTAssertEqual(StubTodoist.requests.count, 3, "then the next span; no halving")
        XCTAssertEqual(listing.count, 2)
    }

    /// API review 3: Todoist's clock two minutes behind this Mac's. The retry must end inside Todoist's past: ending
    /// "now" it was refused again, halved twice, and the read stopped at its fourth request with nothing read.
    func testAPIReview3_AClockAheadOfTodoistsStillReadsEverything() async throws {
        StubTodoist.answer = { request in
            guard let until = Self.query(request)["until"].flatMap(TodoistCompleted.moment) else { return (400, Data()) }
            // Todoist's now: two minutes before the client's (2026-12-02 15:00 UTC).
            if until > Date(timeIntervalSince1970: 1_796_223_600 - 120) {
                return (400, Data(#"{"error_tag":"INVALID_ARGUMENT_VALUE","error_extra":{"argument":"until"},"http_code":400}"#.utf8))
            }
            return (200, Self.page([Self.entry("k\(StubTodoist.requests.count)", at: "2026-12-01T10:00:00Z")]))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 100), now: now) { _ in }
        XCTAssertNil(listing.stop, "the read goes on")
        let untils = StubTodoist.requests.map { Self.query($0)["until"] ?? "" }
        XCTAssertEqual(Array(untils.prefix(2)), ["2026-12-03T15:00:00Z", "2026-12-02T14:50:00Z"], "the same span, ending ten minutes ago")
        XCTAssertEqual(StubTodoist.requests.count, 3, "then the next span; no halving")
        XCTAssertEqual(listing.count, 2)
    }

    /// B: once halves are answered, the windows after them are cut to that width before they are asked.
    func testAPIReview2B_AWidthThatWorkedIsKeptForTheWindowsAfterIt() async throws {
        StubTodoist.answer = { request in
            let q = Self.query(request)
            guard let since = q["since"].flatMap(TodoistCompleted.moment), let until = q["until"].flatMap(TodoistCompleted.moment) else {
                return (400, Data())
            }
            if until.timeIntervalSince(since) > 50 * 86_400 {
                return (400, Data(#"{"error_extra":{"argument":"since"},"http_code":400}"#.utf8))
            }
            return (200, Self.page([Self.entry("e-\(q["since"]!)", at: "2026-12-01T10:00:00Z")]))
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 300), now: now) { _ in }
        XCTAssertNil(listing.stop)
        // 302 days: 89, 89, 89 and 35. The first is refused and halved; the next two are cut in two before they are asked.
        XCTAssertEqual(StubTodoist.requests.count, 8, "not 10: each wide window no longer pays a refusal")
        XCTAssertEqual(listing.count, 7)
    }

    /// B: a page size refused after a cursor starts the span again without the cursor, at 50 a page.
    func testAPIReview2B_ARefusedPageSizeDropsTheCursorItBelongedTo() async throws {
        StubTodoist.answer = { request in
            let q = Self.query(request)
            switch StubTodoist.requests.count {
            case 1: return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")], next: "c.1"))
            case 2: return (400, Data(#"{"error_extra":{"argument":"limit"},"http_code":400}"#.utf8))
            default:
                return q["cursor"] == nil ? (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z"), Self.entry("b", at: "2026-11-30T10:00:00Z")]))
                    : (400, Data(#"{"error_extra":{"argument":"cursor"}}"#.utf8))
            }
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30), now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.entries.map(\.item.id), ["a", "b"])
        let third = Self.query(StubTodoist.requests[2])
        XCTAssertNil(third["cursor"], "a cursor belongs to its parameters")
        XCTAssertEqual(third["limit"], "50")
    }

    /// C: a team workspace's listing that re-serves what the personal listing held is no loop, and says nothing is missing.
    func testAPIReview2C_AWorkspaceReservingWhatWasReadIsNoLoop() async throws {
        StubTodoist.answer = { request in
            let q = Self.query(request)
            guard q["until"] == "2026-12-03T15:00:00Z" else { return (200, Self.page([])) }
            if q["workspace_id"] == nil {
                return (200, Self.page(["a", "b", "c"].map { Self.entry($0, at: "2026-12-01T10:00:00Z") }))
            }
            // Duplicates only, a page at a time, then a cursor that comes back.
            switch q["cursor"] {
            case nil: return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")], next: "w.1"))
            case "w.1": return (200, Self.page([Self.entry("b", at: "2026-12-01T10:00:00Z")], next: "w.2"))
            case "w.2": return (200, Self.page([Self.entry("c", at: "2026-12-01T10:00:00Z")], next: "w.3"))
            case "w.3": return (200, Self.page([Self.entry("a", at: "2026-12-01T10:00:00Z")], next: "w.4"))
            default: return (200, Self.page([Self.entry("b", at: "2026-12-01T10:00:00Z")], next: "w.1"))
            }
        }
        let listing = await client(LogLines()).readCompleted(token: Self.token, account: account(days: 30, workspace: "4242"), now: now) { _ in }
        XCTAssertNil(listing.stop)
        XCTAssertEqual(listing.entries.map(\.item.id), ["a", "b", "c"])
        XCTAssertEqual(StubTodoist.requests.filter { Self.query($0)["workspace_id"] != nil }.count, 5,
                       "four pages of what was read are no loop; the cursor coming back ends it")
        XCTAssertEqual(listing.windowsCut, 0, "everything that span served had been read: nothing is said to be missing")
    }
}

// MARK: - The plan and the write (rules 11 to 19), on a store of its own

@MainActor
final class TodoistCompletedImportTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var folder: URL!
    private var receiptURL: URL!
    private var ledgerURL: URL!
    private let now = Date()

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-188-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        container = nil
        context = nil
    }

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
    private func account() throws -> TodoistAccount { try TodoistAccountFixture.account(now: now) }

    /// The bundled completed listing, read through the real client from the fixture's stand-in.
    private func listing() async throws -> TodoistCompletedListing {
        await FixtureURLProtocol.client.readCompleted(token: "fixture", account: try account(), now: Date()) { _ in }
    }

    private func plan(completed: TodoistCompletedListing?, account: TodoistAccount? = nil) throws -> TodoistPlan {
        TodoistAccountMapping.plan(try account ?? self.account(),
                                   existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil),
                                   now: now, completed: completed)
    }

    @discardableResult
    private func run(_ plan: TodoistPlan, save: (ModelContext) throws -> Void = { try $0.save() }) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
    }

    private func completed() throws -> [TaskItem] {
        try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted }))
    }

    /// Every row of every kind, field for field, by id (rule 11).
    private func rows() throws -> [UUID: String] {
        var out: [UUID: String] = [:]
        func d(_ date: Date?) -> String { date.map { String($0.timeIntervalSinceReferenceDate) } ?? "-" }
        for t in try fetch(TaskItem.self) {
            out[t.id] = [t.title, t.notes, "\(t.priority)", d(t.dueDate), "\(t.hasDueTime)", "\(t.isCompleted)", d(t.completedAt),
                         t.recurrence ?? "-", "\(t.sortOrder)", d(t.createdAt), d(t.updatedAt), t.project?.id.uuidString ?? "-",
                         (t.labels ?? []).map(\.id.uuidString).sorted().joined(separator: ","), "\(t.reminderOffsetMinutes ?? -1)",
                         d(t.deadline), t.locationName ?? "-", "\(t.flipTarget)", "\(t.flipCount)", d(t.flipPeriodStart),
                         t.parent?.id.uuidString ?? "-", d(t.reminderDate), t.switchboard?.id.uuidString ?? "-",
                         "\(t.overdueBecomesTask)"].joined(separator: "|")
        }
        for p in try fetch(Project.self) { out[p.id] = [p.name, p.colorHex, "\(p.sortOrder)", d(p.createdAt), d(p.updatedAt)].joined(separator: "|") }
        for l in try fetch(TaskLabel.self) { out[l.id] = [l.name, l.colorHex, d(l.createdAt), d(l.updatedAt)].joined(separator: "|") }
        for f in try fetch(SavedFilter.self) {
            out[f.id] = [f.name, f.query, f.colorHex, "\(f.sortOrder)", d(f.createdAt), d(f.updatedAt)].joined(separator: "|")
        }
        return out
    }

    // MARK: Rule 17: George's path, and a first import with the switch on

    func testRule17_HeImportedBeforeAndNowOnlyTheCompletedTasksComeAndTheButtonWorks() async throws {
        try await run(plan(completed: nil))
        let tasksBefore = try fetch(TaskItem.self).count
        let plan = try plan(completed: try await listing())
        XCTAssertEqual(plan.taskCount, 0, "his open tasks are all already here")
        // Data review 1: with a record here the run writes completed tasks only; nothing open is new to count.
        XCTAssertEqual(plan.completedReport?.completedOnly, true)
        XCTAssertEqual(plan.completedReport?.openTasksNew, 0)
        XCTAssertEqual(plan.alreadyHereCount, 0, "the open part is not planned")
        XCTAssertEqual(plan.completed.count, 22)
        XCTAssertTrue(plan.hasWork, "the button works with nothing else new")
        XCTAssertEqual(TodoistImportCard.confirmTitle(plan), "Import 22 completed")
        XCTAssertEqual(plan.completedReport?.broughtOpen, 1, "the passport, brought open and completed since")
        let receipt = try await run(plan)
        XCTAssertEqual(receipt.taskIDs, [])
        XCTAssertEqual(receipt.madeCompletedIDs.count, 22)
        XCTAssertEqual(receipt.summary, "22 completed tasks")
        XCTAssertEqual(try fetch(TaskItem.self).count, tasksBefore + 22)
        XCTAssertEqual(try TodoistImporter.loadReceipts(at: receiptURL).count, 2, "a run of its own, undone on its own")
    }

    func testRule17_AFirstImportWithTheSwitchOnBringsBothInOneRun() async throws {
        let plan = try plan(completed: try await listing())
        XCTAssertEqual(plan.taskCount, 52)
        XCTAssertEqual(plan.completed.count, 22)
        XCTAssertEqual(plan.completedReport?.stillOpen, 1, "the passport is open in Todoist: it comes open, once")
        XCTAssertEqual(TodoistImportCard.confirmTitle(plan), "Import 74 tasks", "open and completed together, as the rows above split them")
        let receipt = try await run(plan)
        XCTAssertEqual(receipt.taskIDs.count, 52)
        XCTAssertEqual(receipt.madeCompletedIDs.count, 22)
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Renew the passport" }.count, 1)
        XCTAssertEqual(try TodoistImporter.loadReceipts(at: receiptURL).count, 1)
    }

    // MARK: Rules 4 to 9, written

    func testRules4To9_EachCompletedTaskAsWritten() async throws {
        try await run(plan(completed: nil))
        try await run(plan(completed: try await listing()))
        let done = try completed().filter { $0.parent == nil }
        func one(_ title: String) throws -> TaskItem { try XCTUnwrap(done.first { $0.title == title }, title) }

        // Rule 4: Todoist's moment, when it was added, its own fields.
        let slides = try one("Send the slides")
        XCTAssertTrue(slides.isCompleted)
        XCTAssertEqual(slides.priority, 1)
        XCTAssertEqual(slides.project?.name, "Work")
        XCTAssertEqual(Set((slides.labels ?? []).map(\.name)), ["Focus", "This week"])
        XCTAssertEqual(slides.notes, "The deck from Monday\nDuration in Todoist: 45 minutes\nAssigned in Todoist to Sam")
        XCTAssertNotNil(slides.deadline)
        XCTAssertNotNil(slides.completedAt)
        XCTAssertLessThan(slides.createdAt, slides.completedAt!, "created when Todoist says it was added")

        // Rule 5: no completed task repeats; a repeat's completion has no date; one that did not repeat keeps its due.
        XCTAssertTrue(try completed().allSatisfy { $0.recurrence == nil })
        let plants = done.filter { $0.title == "Water the plants" }
        XCTAssertEqual(plants.count, 5)
        XCTAssertTrue(plants.allSatisfy { $0.dueDate == nil && $0.notes == "Repeated in Todoist: every 3 days" })
        XCTAssertEqual(Set(plants.compactMap(\.completedAt)).count, 5)
        let tokyo = try one("Call the Tokyo office")
        XCTAssertTrue(tokyo.hasDueTime)
        XCTAssertEqual(tokyo.dueDate.map { TodoistCompleted.second(of: $0) },
                       try XCTUnwrap(tokyo.completedAt).addingTimeInterval(-3600).timeIntervalSince1970.rounded().asSecond,
                       "the moment in Tokyo, an hour before it was done")

        // Rule 6: the Group here, none for an archived, deleted or unknown project, with "Was in:" when known.
        XCTAssertNil(try one("File the 2019 return").project)
        XCTAssertEqual(try one("File the 2019 return").notes, "Was in: 2019 Taxes")
        XCTAssertEqual(try one("Hand back the keys").notes, "Was in: Old apartment")
        XCTAssertNil(try one("Return the old router").project)
        XCTAssertEqual(try one("Return the old router").notes, "")
        XCTAssertNil(try one("Book the dentist").project, "the Inbox")
        XCTAssertEqual(try one("Write the press note").project?.name, "Launch", "a team workspace's, in its Group")

        // Rule 7: labels here only, the rest named; a completed switch is no switch.
        XCTAssertEqual((try one("Pick up the dry cleaning").labels ?? []).map(\.name), ["Focus"])
        XCTAssertEqual(try one("Pick up the dry cleaning").notes, "Labels in Todoist: Old errands")
        XCTAssertNil(try fetch(TaskLabel.self).first { $0.name == "Old errands" }, "no label is made")
        let vitamins = done.filter { $0.title == "Take vitamins" && $0.isCompleted }
        XCTAssertEqual(vitamins.count, 2)
        for switchDone in vitamins {
            XCTAssertTrue((switchDone.labels ?? []).contains { $0.name == FlipboardSwitch.labelName })
            XCTAssertFalse(Flipboard.isMember(switchDone), "a completed import is never a switch")
        }

        // Rule 8: each sub-task a task of its own, under its parent.
        XCTAssertEqual(try one("Butter").notes, "Under: Groceries")
        XCTAssertNil(try one("Butter").parent, "a task of its own, no checklist line")
        XCTAssertEqual(try one("Send the invitations").notes, "Under: Plan the birthday party")

        // Rule 9: a section that is a label here.
        XCTAssertEqual((try one("Clean the gutters").labels ?? []).map(\.name), ["Weekend"])
        XCTAssertEqual((try one("Get the flu shot").labels ?? []).map(\.name), ["Pharmacy"])
    }

    // MARK: Rule 11: this import only adds

    func testRule11_NothingAlreadyHereIsChangedFieldForField() async throws {
        try await run(plan(completed: nil))
        // One of his own besides, and one completed by him.
        let mine = TaskItem(title: "Mine")
        context.insert(mine)
        let doneByMe = TaskItem(title: "Water the plants")
        doneByMe.isCompleted = true
        doneByMe.completedAt = Date(timeIntervalSinceNow: -3600)
        context.insert(doneByMe)
        try context.save()
        let before = try rows()
        let counts = (try fetch(Project.self).count, try fetch(TaskLabel.self).count, try fetch(SavedFilter.self).count)

        let receipt = try await run(plan(completed: try await listing()))
        let after = try rows()
        for (id, row) in before { XCTAssertEqual(after[id], row, "an earlier row changed: \(row.prefix(60))") }
        XCTAssertEqual(Set(after.keys).subtracting(before.keys), Set(receipt.madeCompletedIDs), "only the completed tasks were added")
        XCTAssertEqual(try fetch(Project.self).count, counts.0, "no Group")
        XCTAssertEqual(try fetch(TaskLabel.self).count, counts.1, "no label")
        XCTAssertEqual(try fetch(SavedFilter.self).count, counts.2, "no filter")
    }

    // MARK: Rules 12 to 15: nothing twice

    func testRule12_ConnectingAgainBringsNothingAndTheOpenRepeatIsUntouched() async throws {
        try await run(plan(completed: nil))
        let open = try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == "Water the plants" && !$0.isCompleted })
        let openRow = try rows()[open.id]
        try await run(plan(completed: try await listing()))
        XCTAssertEqual(try rows()[open.id], openRow, "the completions do not touch the open task")
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(ledger.tasks["h-01"]?.id, open.id, "the open task's record is its own still")
        XCTAssertEqual(ledger.completions.keys.filter { $0.hasPrefix("h-01@") }.count, 5)

        let again = try plan(completed: try await listing())
        XCTAssertTrue(again.completed.isEmpty)
        XCTAssertEqual(again.completedReport?.alreadyBrought, 22)
        XCTAssertEqual(again.completedReport?.broughtOpen, 1)
        XCTAssertFalse(again.hasWork)
    }

    func testRule13_DeletedHereSinceIsNotBroughtAgainWhetherOpenOrCompleted() async throws {
        try await run(plan(completed: nil))
        try await run(plan(completed: try await listing()))
        for task in try fetch(TaskItem.self) where task.title == "Renew the passport" || task.title == "Paint the fence" { context.delete(task) }
        try context.save()
        let again = try plan(completed: try await listing())
        XCTAssertTrue(again.completed.isEmpty)
        XCTAssertEqual(again.completedReport?.deletedHereSince, 2, "the passport (brought open) and the fence (brought completed)")
    }

    func testRule14_WithNoRecordNothingIsAddedTwice() async throws {
        try await run(plan(completed: try await listing()))
        let count = try completed().count
        try FileManager.default.removeItem(at: ledgerURL)
        let again = try plan(completed: try await listing())
        XCTAssertTrue(again.completed.isEmpty)
        XCTAssertEqual(again.completedReport?.sameTitleAndMoment, 22)
        let receipt = try await run(again)
        XCTAssertEqual(try completed().count, count, "imported again: no completed task added")
        XCTAssertNil(receipt.completedTaskIDs)
    }

    // MARK: Rule 19: the write path, and Undo at this size

    /// The supervisor's ruling on a review of 0.9.21's import: Undo stays offered for good, so its question counts what
    /// of the run he has completed or changed since, before he confirms; for a run of open tasks and of completed ones.
    func testUndosQuestionCountsWhatWasCompletedOrChangedSince() async throws {
        try await run(plan(completed: nil))
        let later = now.addingTimeInterval(3600)
        let open = try fetch(TaskItem.self).filter { $0.parent == nil && !$0.isCompleted }.sorted { $0.title < $1.title }
        open[0].isCompleted = true
        open[0].completedAt = later
        open[0].updatedAt = later
        open[1].isCompleted = true
        open[1].updatedAt = later
        open[2].notes = "his own words"
        open[2].updatedAt = later
        try context.save()
        let model = TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: Reader(account: try account(), completed: { TodoistCompletedListing() }),
                                       backup: { _ in }, reschedule: { _ in }, isInMemory: { false })
        XCTAssertTrue(model.undoQuestion(context: context).contains(" Its tasks go, also the 2 completed and 1 changed here since. "),
                      model.undoQuestion(context: context))

        try await run(plan(completed: try await listing()))
        let done = try XCTUnwrap(try completed().first { $0.title == "Paint the fence" })
        done.isCompleted = false
        done.updatedAt = later
        try context.save()
        model.reloadReceipts()
        XCTAssertTrue(model.undoQuestion(context: context).contains(" Its tasks go, also the 1 changed here since. "), model.undoQuestion(context: context))
        XCTAssertFalse(TodoistImportModel(receiptURL: folder.appending(path: "none.json"), ledgerURL: ledgerURL,
                                          reader: Reader(account: try account(), completed: { TodoistCompletedListing() }),
                                          backup: { _ in }, reschedule: { _ in }, isInMemory: { false })
            .undoQuestion(context: context).contains("here since"))
    }

    func testRule19_UndoTakesBackExactlyTheCompletedTasksOfItsRun() async throws {
        try await run(plan(completed: nil))
        let before = try rows()
        let receipt = try await run(plan(completed: try await listing()))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ledgerURL.path))
        let undone = try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(undone.completed, 22)
        XCTAssertEqual(undone.tasks, 0)
        XCTAssertEqual(try rows(), before, "back exactly as it was")
        XCTAssertTrue(TodoistImportLedger.load(at: ledgerURL).completions.isEmpty)
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL).tasks.count, 55, "the open run's record stays (52 tasks, 3 checklist lines)")
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL).count, 1, "the run before is the last again")
        XCTAssertEqual(TodoistImportModel.undoneMessage(undone), "Removed 22 completed tasks from the last import.")
        // And the completions come again on the next connection.
        let read = try await listing()
        XCTAssertEqual(try plan(completed: read).completed.count, 22)
    }

    /// Data review 4: Undo deletes as 0.9.21 did, so a run of thousands holds the main thread for seconds: the card says
    /// it is working before it begins, and takes no other press meanwhile.
    func testUndoSaysItIsWorkingFirstAndTakesNoOtherPressMeanwhile() async throws {
        try await run(plan(completed: nil))
        try await run(plan(completed: try await listing()))
        let model = model(Reader(account: try account(), completed: { TodoistCompletedListing() }))
        let working = Task { await model.undoShowingWork(context: context) }
        for _ in 0..<200 where model.undoing == nil { await Task.yield() }
        XCTAssertEqual(model.undoing, 22, "the row says how many go")
        XCTAssertTrue(model.isBusy, "no other press is taken while Undo works")
        await working.value
        XCTAssertNil(model.undoing)
        XCTAssertEqual(model.message, "Removed 22 completed tasks from the last import.")
        XCTAssertEqual(model.receipts.count, 1, "the open run is the last again")
    }

    func testRule19_AStopPartWayLeavesUndoExactForWhatWasSaved() async throws {
        try await run(plan(completed: nil))
        let before = try rows()
        let many = TodoistCompletedScaleTests.listing(count: 180, now: now)
        var saves = 0
        do {
            try await run(plan(completed: many)) { context in
                saves += 1
                if saves == 3 { throw CocoaError(.fileWriteOutOfSpace) }
                try context.save()
            }
            XCTFail("the import should have stopped")
        } catch let stopped as TodoistImporter.Stopped {
            XCTAssertEqual(stopped.written, 100)
        }
        let receipt = try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertEqual(receipt.madeCompletedIDs.count, 100, "the receipt names what was saved")
        XCTAssertEqual(try completed().count, 100, "the batch in hand was taken back")
        XCTAssertEqual(Set(try completed().map(\.id)), Set(receipt.madeCompletedIDs))
        let places = TodoistImportLedger.load(at: ledgerURL).completions.values.compactMap(\.id)
        XCTAssertEqual(Set(places), Set(receipt.madeCompletedIDs), "the record names exactly what was saved (each by its moment and its id)")
        try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(try rows(), before)
        XCTAssertTrue(TodoistImportLedger.load(at: ledgerURL).completions.isEmpty)
        // A later run brings what the stop left.
        XCTAssertEqual(try plan(completed: many).completed.count, 180)
    }

    func testRule19_AReceiptWrittenBefore0922StillReadsWithNoCompletedTasks() throws {
        try Data(TodoistAccountImportTests.receiptFrom0920.utf8).write(to: receiptURL)
        let receipt = try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertNil(receipt.completedTaskIDs)
        XCTAssertEqual(receipt.summary, "2 tasks, 1 Group, 1 label")
        // A record written by 0.9.21 (no completions) reads, and is written back as 0.9.21 wrote it.
        let record = #"{"tasks":{"i-01":{"run":"11111111-1111-4111-8111-111111111111","id":"22222222-2222-4222-8222-222222222222"}},"filters":{},"groups":{},"labels":{}}"#
        try Data(record.utf8).write(to: ledgerURL)
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(ledger.tasks.count, 1)
        XCTAssertTrue(ledger.completions.isEmpty)
        try ledger.save(at: ledgerURL)
        let written = try XCTUnwrap(String(data: Data(contentsOf: ledgerURL), encoding: .utf8))
        XCTAssertFalse(written.contains("completions"))
    }

    // MARK: The card's model: the switch, the token, Cancel

    private struct Reader: TodoistAccountReading {
        var account: TodoistAccount
        var completed: @Sendable () -> TodoistCompletedListing
        final class Tokens: @unchecked Sendable { var seen: [String] = [] }
        let tokens = Tokens()
        func readAccount(token: String) async throws -> TodoistAccount { account }
        func readCompleted(token: String, account: TodoistAccount, now: Date,
                           progress: @escaping @MainActor @Sendable (TodoistCompletedProgress) -> Void) async -> TodoistCompletedListing {
            tokens.seen.append(token)
            await progress(.read(7))
            return completed()
        }
    }

    private var reschedules = 0
    private func model(_ reader: Reader) -> TodoistImportModel {
        TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: reader, backup: { _ in },
                           reschedule: { [unowned self] _ in reschedules += 1 }, isInMemory: { false })
    }

    private func waitForRead(_ model: TodoistImportModel) async {
        for _ in 0..<200 where model.completedReading != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testRules1And2_TheSwitchReadsWithTheTokenTheCardHoldsThenForgetsIt() async throws {
        let listing = try await listing()
        let reader = Reader(account: try account(), completed: { listing })
        let model = model(reader)
        model.openToken()
        model.token = "  secret-token-value \n"
        await model.connect(context: context)
        XCTAssertEqual(model.token, "", "the field forgets it at once, as before")
        XCTAssertTrue(model.holdsToken, "the card holds it for the completed listing")
        XCTAssertFalse(model.bringCompleted, "off by default")
        let off = try XCTUnwrap(model.plan)
        XCTAssertTrue(off.completed.isEmpty)
        XCTAssertNil(off.completedReport)

        model.setBringCompleted(true, context: context)
        await waitForRead(model)
        XCTAssertEqual(reader.tokens.seen, ["secret-token-value"])
        XCTAssertFalse(model.holdsToken, "read once, then forgotten")
        XCTAssertEqual(model.plan?.completed.count, 22)
        XCTAssertEqual(model.completedSubtitle, "24 read from Todoist")

        // Off again: 0.9.21's plan, and the read is kept for the switch to come back to.
        model.setBringCompleted(false, context: context)
        XCTAssertEqual(model.plan, off)
        model.setBringCompleted(true, context: context)
        XCTAssertEqual(model.plan?.completed.count, 22)
        XCTAssertEqual(reader.tokens.seen.count, 1, "no second read")

        await model.run(context: context)
        XCTAssertEqual(model.message, "Imported 52 tasks, 22 completed tasks, 11 Groups, 9 labels, 6 filters from Todoist.")
        XCTAssertNil(model.completedRead)
        XCTAssertFalse(model.bringCompleted)
    }

    func testTheTokenGoesWithThePreviewAndASwitchWithNoTokenSaysConnectAgain() async throws {
        let model = model(Reader(account: try account(), completed: { TodoistCompletedListing() }))
        model.openToken()
        model.token = "secret-token-value"
        await model.connect(context: context)
        XCTAssertTrue(model.holdsToken)
        model.cancel()
        XCTAssertFalse(model.holdsToken, "the preview closed: forgotten")

        model.openToken()
        model.token = "secret-token-value"
        await model.connect(context: context)
        model.setBringCompleted(true, context: context)
        await waitForRead(model)
        model.setBringCompleted(false, context: context)
        model.completedRead = nil
        model.setBringCompleted(true, context: context)
        XCTAssertFalse(model.bringCompleted)
        XCTAssertEqual(model.previewNote, TodoistImportModel.connectAgainSentence)
    }

    /// API review 2, E: while Todoist has asked the read to wait, the card says so, and for how long.
    func testAPIReview2E_TheCardSaysWhenTodoistAskedItToWait() async throws {
        StubTodoist.reset()
        StubTodoist.headers = { request in
            request.url?.path == "/api/v1/tasks/completed/by_completion_date" && StubTodoist.requests.count == 4 ? ["Retry-After": "2"] : [:]
        }
        StubTodoist.answer = { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/sync" { return (200, Data(TodoistAccountReadTestsJSON.small.utf8)) }
            if path == "/api/v1/projects/archived" { return (200, Data(#"{"results":[],"next_cursor":null}"#.utf8)) }
            if StubTodoist.requests.count == 4 { return (429, Data()) }
            return (200, TodoistCompletedReadTests.page([TodoistCompletedReadTests.entry("w\(StubTodoist.requests.count)", at: "2026-11-01T10:00:00Z", project: "p1")]))
        }
        defer { StubTodoist.reset() }
        let client = TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]))
        let model = TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: client, backup: { _ in },
                                       reschedule: { _ in }, isInMemory: { false })
        model.openToken()
        model.token = TodoistCompletedReadTests.token
        await model.connect(context: context)
        model.setBringCompleted(true, context: context)
        var seen: [String] = []
        for _ in 0..<4000 where model.completedReading != nil {
            if seen.last != model.completedReadingText { seen.append(model.completedReadingText) }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(seen.contains("Todoist asked HITList to wait 2 s"), "\(seen)")
        XCTAssertTrue(seen.contains { $0.hasPrefix("Reading completed tasks…") }, "\(seen)")
        XCTAssertNil(model.completedRead?.stop)
    }

    func testCancelOnTheReadStopsItAndWhatItReadCanStillBeImported() async throws {
        StubTodoist.reset()
        StubTodoist.answer = { request in
            let path = request.url?.path ?? ""
            if path == "/api/v1/sync" { return (200, Data(TodoistAccountReadTestsJSON.small.utf8)) }
            if path == "/api/v1/projects/archived" { return (200, Data(#"{"results":[],"next_cursor":null}"#.utf8)) }
            // Slow enough to be stopped part way.
            Thread.sleep(forTimeInterval: 0.02)
            let n = StubTodoist.requests.count
            return (200, TodoistCompletedReadTests.page([TodoistCompletedReadTests.entry("x\(n)", at: "2026-11-01T10:00:00Z", project: "p1")],
                                                         next: "more.pages"))
        }
        defer { StubTodoist.reset() }
        let client = TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]))
        let model = TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: client, backup: { _ in },
                                       reschedule: { _ in }, isInMemory: { false })
        model.openToken()
        model.token = TodoistCompletedReadTests.token
        await model.connect(context: context)
        XCTAssertEqual(model.phase, .preview)
        model.setBringCompleted(true, context: context)
        for _ in 0..<500 where (model.completedReading ?? 0) < 5 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(model.isBusy, "while it reads, the ways in and Undo wait")
        model.stopCompletedRead()
        XCTAssertEqual(model.completedSubtitle, "Stopping…")
        await waitForRead(model)
        let read = try XCTUnwrap(model.completedRead)
        XCTAssertEqual(read.stop, .cancelled)
        XCTAssertGreaterThanOrEqual(read.count, 5)
        XCTAssertTrue(model.plan?.completedNotes.first?.hasPrefix("The read stopped after") ?? false)
        XCTAssertTrue(model.plan?.completedNotes.first?.contains("(you stopped it)") ?? false)
        XCTAssertEqual(model.plan?.completed.count, read.count, "what it read can still be imported")
        XCTAssertFalse(model.holdsToken)
    }
}

private extension TimeInterval {
    var asSecond: Int64 { Int64(self) }
}

// MARK: - Item 20: a run of 5,000, measured

@MainActor
final class TodoistCompletedScaleTests: XCTestCase {
    /// `count` generated completed entries (not bundled), as the listing would hold them.
    nonisolated static func listing(count: Int, now: Date) -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        let decoder = JSONDecoder()
        for entry in TodoistCompletedFixture.generated(count, now: now) {
            if let decoded = try? decoder.decode(TodoistCompletedEntry.self, from: entry.json) { listing.add(decoded) }
        }
        return listing
    }

    static func residentMegabytes() -> Double {
        var info = mach_task_basic_info()
        var size = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &size) }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    /// The numbers item 20 asks for, printed as one line each ("188-MEASURE …") for the report; the bounds are loose,
    /// only there to catch a run that has gone wrong by an order of magnitude. (500 but in a whole run.)
    func testItem20_FiveThousandCompletedOnAStoreHoldingTheActiveImport() async throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let folder = FileManager.default.temporaryDirectory.appending(path: "todoist-188-scale-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let receiptURL = folder.appending(path: "receipt.json"), ledgerURL = folder.appending(path: "ids.json")
        let now = Date()
        let account = try TodoistAccountFixture.account(now: now)
        _ = try await TodoistImporter.run(TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL), now: now),
                                          in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
        let many = TestDepth.of(500, whole: 5_000)
        let listing = Self.listing(count: many, now: now)
        XCTAssertEqual(listing.count, many)

        var clock = ContinuousClock.now
        func lap() -> Double {
            let end = ContinuousClock.now
            let seconds = Double((end - clock).components.attoseconds) / 1e18 + Double((end - clock).components.seconds)
            clock = end
            return seconds
        }
        let memoryBefore = Self.residentMegabytes()
        _ = lap()
        let existing = try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: true)
        let plan = TodoistAccountMapping.plan(account, existing: existing, now: now, completed: listing)
        let planned = lap()
        XCTAssertEqual(plan.completed.count, many)

        // Every save of this store, when it came, and how long the main thread was held at once.
        final class Saves: @unchecked Sendable { var at: [Date] = [] }
        let saveTimes = Saves()
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in
            saveTimes.at.append(Date())
        }
        var progressCalls = 0
        var peak = memoryBefore
        var longestStep = 0.0
        var stepStart = ContinuousClock.now
        _ = lap()
        let receipt = try await TodoistImporter.run(plan, in: context, now: now, backup: { _ in }, receiptURL: receiptURL,
                                                    ledgerURL: ledgerURL) { _ in
            progressCalls += 1
            peak = max(peak, Self.residentMegabytes())
            let end = ContinuousClock.now
            let step = end - stepStart
            longestStep = max(longestStep, Double(step.components.seconds) + Double(step.components.attoseconds) / 1e18)
            stepStart = end
        }
        let written = lap()
        NotificationCenter.default.removeObserver(observer)
        let saves = saveTimes.at
        XCTAssertEqual(receipt.madeCompletedIDs.count, many)
        let gaps = zip(saves.dropFirst(), saves).map { $0.timeIntervalSince($1) }
        let receiptBytes = (try? Data(contentsOf: receiptURL).count) ?? 0
        let ledgerBytes = (try? Data(contentsOf: ledgerURL).count) ?? 0

        _ = lap()
        let undone = try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        let undid = lap()
        XCTAssertEqual(undone.completed, many)

        print(String(format: "188-MEASURE plan %.2f s; import %.2f s in %d saves, %d progress steps, longest step %.3f s, widest gap between saves %.3f s; memory %.0f MB before, %.0f MB at most; receipt %d bytes, record %d bytes; undo %.2f s",
                     planned, written, saves.count, progressCalls, longestStep, gaps.max() ?? 0, memoryBefore, peak, receiptBytes, ledgerBytes, undid))
        XCTAssertLessThan(planned, 30)
        XCTAssertLessThan(written, 300)
        XCTAssertLessThan(undid, 120)
    }
}

// MARK: - The data reviewer's sequences (brief 188, round 3), kept in the suite

@MainActor
final class Review188AppTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var folder: URL!
    private var receiptURL: URL!
    private var ledgerURL: URL!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-rev188-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        container = nil
        context = nil
    }

    typealias A = TodoistAccount

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }

    private func item(_ id: String, _ content: String, project: String = "work", parent: String? = nil,
                      labels: [String] = []) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: content)
        item.parentID = parent
        item.labels = labels
        return item
    }

    private func account(_ items: [A.Item]) -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                            A.Project(id: "work", name: "Work", color: "blue", childOrder: 1),
                            A.Project(id: "home", name: "Home", color: "green", childOrder: 2)]
        account.items = items
        account.labels = [A.Label(id: "l-focus", name: "Focus"), A.Label(id: "l-err", name: "Errands")]
        return account
    }

    private func done(_ id: String, _ content: String, project: String = "work", labels: [String] = [], at moment: Date) -> TodoistCompletedEntry {
        var item = item(id, content, project: project, labels: labels)
        item.checked = true
        return TodoistCompletedEntry(item: item, completedAtText: TodoistCompleted.queryText(moment), completedAt: moment)
    }

    private func listing(_ entries: [TodoistCompletedEntry]) -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        for entry in entries { listing.add(entry) }
        return listing
    }

    private func plan(_ account: A, _ completed: TodoistCompletedListing?) throws -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil),
                                   now: Date(), completed: completed)
    }

    @discardableResult
    private func run(_ plan: TodoistPlan, save: (ModelContext) throws -> Void = { try $0.save() }) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: Date(), backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
    }

    /// Every row, field for field, with its relationships both ways.
    private func rows() throws -> [UUID: String] {
        var out: [UUID: String] = [:]
        func d(_ date: Date?) -> String { date.map { String($0.timeIntervalSinceReferenceDate) } ?? "-" }
        func ids(_ list: [TaskItem]?) -> String { (list ?? []).map(\.id.uuidString).sorted().joined(separator: ",") }
        for t in try fetch(TaskItem.self) {
            out[t.id] = [t.title, t.notes, "\(t.priority)", d(t.dueDate), "\(t.hasDueTime)", "\(t.isCompleted)", d(t.completedAt),
                         t.recurrence ?? "-", "\(t.sortOrder)", d(t.createdAt), d(t.updatedAt), t.project?.id.uuidString ?? "-",
                         (t.labels ?? []).map(\.id.uuidString).sorted().joined(separator: ","), "\(t.reminderOffsetMinutes ?? -1)",
                         d(t.deadline), t.locationName ?? "-", t.parent?.id.uuidString ?? "-", d(t.reminderDate), ids(t.subtasks)]
                .joined(separator: "|")
        }
        for p in try fetch(Project.self) { out[p.id] = [p.name, p.colorHex, "\(p.sortOrder)", d(p.createdAt), d(p.updatedAt), ids(p.tasks)].joined(separator: "|") }
        for l in try fetch(TaskLabel.self) { out[l.id] = [l.name, l.colorHex, d(l.createdAt), d(l.updatedAt), ids(l.tasks)].joined(separator: "|") }
        for f in try fetch(SavedFilter.self) {
            out[f.id] = [f.name, f.query, f.colorHex, "\(f.sortOrder)", d(f.createdAt), d(f.updatedAt)].joined(separator: "|")
        }
        return out
    }

    /// A row with the ids in `gone` taken out of its relationship lists.
    private func without(_ gone: Set<String>, _ row: String) -> String {
        row.split(separator: "|", omittingEmptySubsequences: false).map { field in
            field.contains(",") || gone.contains(String(field))
                ? field.split(separator: ",").filter { !gone.contains(String($0)) }.joined(separator: ",") : String(field)
        }.joined(separator: "|")
    }

    private final class Hints: @unchecked Sendable {
        let lock = NSLock()
        var all: [Set<SyncKey>?] = []
        func add(_ keys: Set<SyncKey>?) { lock.lock(); all.append(keys); lock.unlock() }
    }

    private func task(_ title: String) throws -> TaskItem {
        try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == title }, title)
    }

    // His morning: 0.9.21's import (R1), then his day; then the completed run (R2); Undo R2, then Undo R1.
    func testUndoOfBothRunsAfterHisDayTakesExactlyTheRunAndTheEngineSeesEveryDeletion() async throws {
        let mine = Project(name: "Mine")
        context.insert(mine)
        let mineTask = TaskItem(title: "Mine task", project: mine)
        context.insert(mineTask)
        try context.save()

        let a = account([item("o-done", "Book flights"), item("o-rename", "Draft memo"), item("o-move", "Buy paint", project: "home"),
                         item("o-line", "Pack", project: "home"), item("o-sock", "Socks", project: "home", parent: "o-line"),
                         item("o-repeat", "Stretch"), item("o-shared", "Plan party"), item("o-label", "Read book", project: "home", labels: ["Focus"]),
                         item("o-plain", "Call plumber")])
        let r1 = try await run(try plan(a, nil))
        XCTAssertEqual(r1.taskIDs.count, 8)

        // His day.
        let work = try XCTUnwrap(try fetch(Project.self).first { $0.name == "Work" })
        let focus = try XCTUnwrap(try fetch(TaskLabel.self).first { $0.name == "Focus" })
        let personal = TaskLabel(name: "Personal")
        context.insert(personal)
        TaskActions.toggleCompletion(try task("Book flights"), in: context, now: Date().addingTimeInterval(60))
        try task("Draft memo").title = "Draft the memo"
        try task("Buy paint").project = mine
        _ = try TaskActions.addSubtask("Charger", to: try task("Pack"), in: context)
        try task("Stretch").recurrence = RecurrenceRule(frequency: .daily).encoded
        context.delete(try task("Plan party")) // moved to Shared Tasks: the row here is deleted
        try task("Read book").labels = [focus, personal]
        let hisInWork = TaskItem(title: "His in Work", project: work)
        context.insert(hisInWork)
        let hisFocus = TaskItem(title: "His focus", labels: [focus])
        context.insert(hisFocus)
        try context.save()
        let afterHisDay = try rows()

        // R2: completed tasks only (the switch on).
        let base = Date().addingTimeInterval(-86_400 * 30)
        var entries: [TodoistCompletedEntry] = []
        for n in 0..<120 {
            let project: String = n % 2 == 0 ? "work" : "home"
            let labels: [String] = n % 3 == 0 ? ["Focus"] : []
            let at: Date = base.addingTimeInterval(Double(n) * 600)
            entries.append(done("c\(n)", "Done \(n)", project: project, labels: labels, at: at))
        }
        let p2 = try plan(a, listing(entries))
        XCTAssertEqual(p2.taskCount, 0, "nothing open is new")
        XCTAssertEqual(p2.completed.count, 120)
        let r2 = try await run(p2)
        XCTAssertEqual(r2.madeCompletedIDs.count, 120)
        let afterR2 = try rows()
        let newIDs = Set(r2.madeCompletedIDs.map(\.uuidString))
        for (id, row) in afterHisDay {
            XCTAssertEqual(without(newIDs, try XCTUnwrap(afterR2[id])), row, "rule 11: an earlier row changed")
        }

        // Undo R2, watched as the engine watches.
        let hints = Hints()
        let deletions = SyncDeletionLog(ledger: nil)
        let observer = SyncSaveHintObserver(container: container, deletions: deletions) { keys in hints.add(keys) }
        let undone2 = try TodoistImporter.undo(r2, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(undone2.completed, 120)
        XCTAssertEqual(try rows(), afterHisDay, "Undo of the completed run leaves his day exactly")
        XCTAssertFalse(hints.all.contains { $0 == nil }, "no save said 'everything': \(hints.all.count) saves")
        let taken = Set(deletions.all().filter { $0.type == "TaskItem" }.map(\.name))
        XCTAssertEqual(taken, newIDs, "every deletion taken down before it was saved")
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL), [r1], "the open run's receipt is intact")
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL).tasks.count, 9, "the open run's record is intact")

        // Undo R1, his real one, after his day.
        let beforeR1Undo = try rows()
        let undone1 = try TodoistImporter.undo(r1, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        observer.stop()
        XCTAssertEqual(undone1.tasksKept, 1, "Pack holds his Charger")
        let after = try rows()
        let goneIDs = Set(beforeR1Undo.keys).subtracting(after.keys)
        let goneTitles = Set(goneIDs.compactMap { beforeR1Undo[$0]?.split(separator: "|").first.map(String.init) })
        XCTAssertEqual(goneTitles, ["Book flights", "Draft the memo", "Buy paint", "Stretch", "Read book", "Call plumber", "Errands"])
        XCTAssertEqual(try task("Mine task").project?.id, mine.id)
        XCTAssertEqual(try task("His in Work").project?.name, "Work")
        XCTAssertEqual(try task("His focus").labels?.map(\.name), ["Focus"])
        XCTAssertEqual((try task("Pack").subtasks ?? []).map(\.title).sorted(), ["Charger", "Socks"])
        XCTAssertEqual(try task("Pack").project?.name, "Home")
        XCTAssertEqual(personal.tasks ?? [], [], "his label lets go only of the imported task")
        let named = Set(r1.taskIDs + r1.checklistIDs + r1.groupIDs + r1.labelIDs)
        let goneNames = Set(goneIDs.map(\.uuidString))
        for (id, row) in beforeR1Undo where !named.contains(id) {
            guard let now = after[id] else { XCTFail("a row he did not import went: \(row.prefix(40))"); continue }
            XCTAssertEqual(now, without(goneNames, row), "a row he did not import changed")
        }
        let takenAll = Set(deletions.all().map(\.name))
        for id in goneIDs { XCTAssertTrue(takenAll.contains(id.uuidString), "a deletion not taken down: \(beforeR1Undo[id]?.prefix(30) ?? "")") }
        XCTAssertFalse(hints.all.contains { $0 == nil }, "no save said 'everything'")
    }

    // Why an Undo's save is a hint of "everything": what didSave names, and what the observer took down at willSave.
    func testWhatUndosSaveTellsTheEngine() async throws {
        let a = account([item("o1", "Open one", labels: ["Focus"])])
        try await run(try plan(a, nil))
        let base = Date().addingTimeInterval(-86_400 * 30)
        var entries: [TodoistCompletedEntry] = []
        for n in 0..<6 {
            let labels: [String] = n % 2 == 0 ? ["Focus"] : []
            entries.append(done("c\(n)", "Done \(n)", project: "work", labels: labels, at: base.addingTimeInterval(Double(n) * 600)))
        }
        let r2 = try await run(try plan(a, listing(entries)))
        final class Seen: @unchecked Sendable { var lines: [String] = [] }
        let seen = Seen()
        let ctx = context!
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            guard let saving = note.object as? ModelContext, saving === ctx else { return }
            func ids(_ key: ModelContext.NotificationKey) -> [PersistentIdentifier] {
                (note.userInfo?[key.rawValue] as? [PersistentIdentifier]) ?? Array((note.userInfo?[key.rawValue] as? Set<PersistentIdentifier>) ?? [])
            }
            let updated = ids(.updatedIdentifiers)
            let unregistered = updated.filter { id in
                if id.entityName == "TaskItem" { return (saving.registeredModel(for: id) as TaskItem?) == nil }
                if id.entityName == "Project" { return (saving.registeredModel(for: id) as Project?) == nil }
                if id.entityName == "TaskLabel" { return (saving.registeredModel(for: id) as TaskLabel?) == nil }
                return false
            }
            seen.lines.append("inserted=\(ids(.insertedIdentifiers).count) updated=\(updated.map(\.entityName)) deleted=\(ids(.deletedIdentifiers).count) invalidated=\(ids(.invalidatedAllIdentifiers).count) unregisteredUpdated=\(unregistered.map(\.entityName))")
        }
        let hints = Hints()
        let deletions = SyncDeletionLog(ledger: nil)
        let observer = SyncSaveHintObserver(container: container, deletions: deletions) { keys in hints.add(keys) }
        try TodoistImporter.undo(r2, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        observer.stop()
        NotificationCenter.default.removeObserver(token)
        print("R188-UNDO-SAVES \(seen.lines) hints=\(hints.all.map { $0.map { "\($0.count) keys" } ?? "everything" }) taken=\(deletions.all().count)")
        XCTAssertFalse(hints.all.contains { $0 == nil }, "\(seen.lines)")
    }

    // What the import's own saves tell the engine (the Group and labels given after insert).
    func testWhatTheImportsSavesTellTheEngine() async throws {
        var openItems: [A.Item] = [item("o1", "Open one", labels: ["Focus"])]
        for n in 0..<60 { openItems.append(item("op\(n)", "Open \(n)", project: n % 2 == 0 ? "work" : "home", labels: n % 3 == 0 ? ["Focus"] : [])) }
        let a = account(openItems)
        let openHints = Hints()
        let openObserver = SyncSaveHintObserver(container: container, deletions: SyncDeletionLog(ledger: nil)) { keys in openHints.add(keys) }
        try await run(try plan(a, nil))
        openObserver.stop()
        print("R188-OPEN-IMPORT-SAVES \(openHints.all.map { $0.map { "\($0.count) keys" } ?? "everything" })")
        let base = Date().addingTimeInterval(-86_400 * 30)
        var entries: [TodoistCompletedEntry] = []
        for n in 0..<120 {
            let labels: [String] = n % 2 == 0 ? ["Focus"] : []
            let project: String = n % 3 == 0 ? "home" : "work"
            entries.append(done("c\(n)", "Done \(n)", project: project, labels: labels, at: base.addingTimeInterval(Double(n) * 600)))
        }
        let hints = Hints()
        let deletions = SyncDeletionLog(ledger: nil)
        let observer = SyncSaveHintObserver(container: container, deletions: deletions) { keys in hints.add(keys) }
        try await run(try plan(a, listing(entries)))
        observer.stop()
        print("R188-IMPORT-SAVES \(hints.all.map { $0.map { "\($0.count) keys" } ?? "everything" })")
        // Round 3, item 6 (`TodoistSaveHintsOnDiskTests`): so on disk too, and for 0.9.21's open import and any new task:
        // the rows a save inserts are not registered under their permanent ids at didSave, so the hint cannot name
        // them. The engine's to change (`SyncSaveHints`), not the import's; this says so until it is, then fails.
        XCTExpectFailure("an insert's save hints 'everything' (the engine's hint, not the import's)") {
            XCTAssertFalse(hints.all.contains { $0 == nil }, "an import save said 'everything'")
        }
    }

    // The speed mend: a batch cut by an error leaves every saved completed task with its Group and labels.
    func testABatchCutByAnErrorLeavesEverySavedCompletedTaskWithItsGroupAndLabels() async throws {
        let a = account([item("o1", "Open one", labels: ["Focus"])])
        try await run(try plan(a, nil))
        let base = Date().addingTimeInterval(-86_400 * 30)
        var entries: [TodoistCompletedEntry] = []
        for n in 0..<130 {
            let project: String = n % 2 == 0 ? "work" : "home"
            let labels: [String] = n % 3 == 0 ? ["Focus", "Errands"] : []
            let at: Date = base.addingTimeInterval(Double(n) * 600)
            entries.append(done("c\(n)", "Done \(n)", project: project, labels: labels, at: at))
        }
        let p = try plan(a, listing(entries))
        var saves = 0
        do {
            try await run(p) { context in
                saves += 1
                if saves == 2 { throw CocoaError(.fileWriteOutOfSpace) }
                try context.save()
            }
            XCTFail("should stop")
        } catch is TodoistImporter.Stopped {}
        var byTitle: [String: TodoistPlannedTask] = [:]
        for planned in p.completed where byTitle[planned.title] == nil { byTitle[planned.title] = planned }
        let saved = try fetch(TaskItem.self).filter(\.isCompleted)
        XCTAssertEqual(saved.count, 50)
        for task in saved {
            let planned = try XCTUnwrap(byTitle[task.title])
            XCTAssertEqual(task.project?.name, planned.groupName, task.title)
            XCTAssertEqual(Set((task.labels ?? []).map(\.name)), Set(planned.labels), task.title)
        }
        XCTAssertFalse(try fetch(TaskItem.self).contains { $0.title.isEmpty })
    }

    // F-B in the app: a Group and a label the first import made, deleted here; the completed run makes them again.
    func testAGroupAndLabelHeDeletedComeBackWithTheCompletedRun() async throws {
        let a = account([item("o1", "Open one")])
        try await run(try plan(a, nil))
        for group in try fetch(Project.self) where group.name == "Home" { context.delete(group) }
        for label in try fetch(TaskLabel.self) where label.name == "Errands" { context.delete(label) }
        try context.save()
        let p = try plan(a, listing([done("c1", "Mow the lawn", project: "home", labels: ["Errands"], at: Date().addingTimeInterval(-86_400))]))
        XCTAssertEqual(TodoistImportCard.confirmTitle(p), "Import 1 completed")
        try await run(p)
        XCTAssertNil(try fetch(Project.self).first { $0.name == "Home" }, "a Group he deleted came back")
        XCTAssertNil(try fetch(TaskLabel.self).first { $0.name == "Errands" }, "a label he deleted came back")
        XCTAssertEqual(try task("Mow the lawn").project?.name, nil)
    }

    // F-C in the app: his own task matched a Todoist one by title and Group on day 1; he completed it today.
    func testHisTaskCompletedHereComesBackOpenWithTheCompletedRun() async throws {
        let work = Project(name: "Work")
        context.insert(work)
        let his = TaskItem(title: "Call the bank", project: work)
        context.insert(his)
        try context.save()
        let a = account([item("t1", "Call the bank")])
        let r1 = try await run(try plan(a, nil))
        XCTAssertEqual(r1.taskIDs.count, 0, "day 1: already here by title and Group")
        TaskActions.toggleCompletion(his, in: context, now: Date())
        let p = try plan(a, listing([done("c1", "Something old", at: Date().addingTimeInterval(-86_400))]))
        try await run(p)
        let open = try fetch(TaskItem.self).filter { $0.title == "Call the bank" && !$0.isCompleted }
        XCTAssertEqual(open.count, 0, "the task he completed here today is back open (the button read \(TodoistImportCard.confirmTitle(p)))")
    }

    // Mend 3 through the app's own record: two tasks of one title completed in one bulk action, a read stopped after the
    // first, then a read of both. The second comes: rule 14 is not offered the first's row, which the record names.
    func testTwoTasksOfOneTitleAcrossAStoppedReadBothCome() async throws {
        let a = account([item("o1", "Open one")])
        try await run(try plan(a, nil))
        let at = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 86_400).rounded(.down))
        var stopped = listing([done("a", "Water the plants", project: "work", at: at)])
        stopped.stop = .cancelled
        let first = try await run(try plan(a, stopped))
        XCTAssertEqual(first.madeCompletedIDs.count, 1)
        let both = listing([done("a", "Water the plants", project: "work", at: at),
                            done("b", "Water the plants", project: "home", at: at.addingTimeInterval(0.4))])
        let p = try plan(a, both)
        XCTAssertEqual(p.completedReport?.alreadyBrought, 1, "A, by the record")
        XCTAssertEqual(p.completedReport?.sameTitleAndMoment, 0)
        XCTAssertEqual(p.completed.map(\.projectName), ["Home"], "B comes")
        try await run(p)
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Water the plants" && $0.isCompleted }.count, 2)
        // With the record lost, rule 14 stands in for it: both are here by title and second, nothing comes twice.
        try FileManager.default.removeItem(at: ledgerURL)
        XCTAssertEqual(try plan(a, both).completed.count, 0)
    }

    // Mend 2 in the open part: connected again with the switch off (0.9.21 made the Group and label again, and filed
    // the new task in them), a Group and a label he deleted are not made again and the new task says where it was.
    func testConnectedAgainAGroupAndLabelHeDeletedAreNotMadeAgain() async throws {
        let a = account([item("o1", "Open one", project: "home", labels: ["Errands"])])
        try await run(try plan(a, nil))
        for group in try fetch(Project.self) where group.name == "Home" { context.delete(group) }
        for label in try fetch(TaskLabel.self) where label.name == "Errands" { context.delete(label) }
        try context.save()
        var later = a
        later.items.append(item("o2", "New in Home", project: "home", labels: ["Errands", "Focus"]))
        let p = try plan(later, nil)
        XCTAssertEqual(p.groupsToMake, [])
        XCTAssertEqual(p.labelsToMake, [])
        XCTAssertEqual(p.tasks.map(\.title), ["New in Home"])
        let receipt = try await run(p)
        XCTAssertEqual(receipt.groupIDs, [])
        XCTAssertEqual(receipt.labelIDs, [])
        let made = try task("New in Home")
        XCTAssertNil(made.project, "into the Inbox")
        XCTAssertEqual((made.labels ?? []).map(\.name), ["Focus"])
        XCTAssertEqual(made.notes, "Labels in Todoist: Errands\nWas in: Home")
        XCTAssertNil(try fetch(Project.self).first { $0.name == "Home" }, "a Group he deleted came back")
        XCTAssertNil(try fetch(TaskLabel.self).first { $0.name == "Errands" }, "a label he deleted came back")
        // And the next connection still knows them as deleted here.
        let again = try plan(later, nil)
        XCTAssertEqual(again.account?.groupsDeletedHere, ["Home"])
        XCTAssertFalse(again.hasWork)
    }

    // Mend 1's record: a Todoist task matched to his by title and Group is recorded against his task, kept by Undo of
    // the run, so once he completes his own it does not come again, open, on a connection with the switch off either.
    func testATitleMatchIsRecordedAgainstHisTaskAndOutlivesUndo() async throws {
        let work = Project(name: "Work")
        context.insert(work)
        let his = TaskItem(title: "Call the bank", project: work)
        context.insert(his)
        try context.save()
        let a = account([item("t1", "Call the bank"), item("t2", "Book the venue")])
        let r1 = try await run(try plan(a, nil))
        XCTAssertEqual(r1.taskIDs.count, 1, "only Book the venue is made")
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL).tasks["t1"]?.id, his.id)
        TaskActions.toggleCompletion(his, in: context, now: Date())
        let again = try plan(a, nil)
        XCTAssertEqual(again.tasks.map(\.title), [], "his, completed here, does not come back open")
        XCTAssertEqual(again.account?.alreadyBrought, 2)
        try TodoistImporter.undo(r1, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL).tasks["t1"]?.id, his.id, "Undo keeps the record of his own task")
        XCTAssertNil(TodoistImportLedger.load(at: ledgerURL).tasks["t2"], "and forgets what it removed")
        XCTAssertNotNil(try fetch(TaskItem.self).first { $0.id == his.id }, "his task stays")
        XCTAssertEqual(try plan(a, nil).tasks.map(\.title), ["Book the venue"], "what Undo removed comes again")
    }

    // Round 4b: George's record is 0.9.21's: no title match written, and none of the marks 0.9.22 writes. Its first
    // run is the receipt's moment (else its earliest task's); an open task Todoist made before it that the record does
    // not name stays in Todoist on both roads, listed for the copy; one made since comes; the next run writes the moment
    // down. A record begun by 0.9.22 holds nothing back.
    func testA0921RecordsFirstRunIsItsReceiptsAndATaskMatchedThenStaysInTodoist() async throws {
        let work = Project(name: "Work")
        context.insert(work)
        let his = TaskItem(title: "Call the bank", project: work)
        context.insert(his)
        try context.save()
        func made(_ item: A.Item, _ at: Date) -> A.Item {
            var item = item
            item.addedAt = ISO8601DateFormatter().string(from: at)
            return item
        }
        let monthAgo = Date().addingTimeInterval(-86_400 * 30)
        let a = account([made(item("t1", "Call the bank"), monthAgo), made(item("t2", "Book the venue"), monthAgo)])
        let r1 = try await run(try plan(a, nil))
        XCTAssertEqual(r1.taskIDs.count, 1, "Call the bank matched his by title")
        var as0921 = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertTrue(as0921.recordsMatches, "a record 0.9.22 begins says it writes its title matches down")
        XCTAssertNil(as0921.matchesUnrecordedBefore)
        as0921.recordsMatches = false
        XCTAssertNotNil(as0921.tasks.removeValue(forKey: "t1"))
        try as0921.save(at: ledgerURL)
        let written = String(decoding: try Data(contentsOf: ledgerURL), as: UTF8.self)
        XCTAssertFalse(written.contains("recordsMatches") || written.contains("matchesUnrecordedBefore"), "as 0.9.21 wrote it")
        TaskActions.toggleCompletion(his, in: context, now: Date())

        var later = a
        later.items.append(made(item("t3", "Added since"), Date().addingTimeInterval(3_600)))
        let existing = try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, receiptURL: receiptURL)
        XCTAssertEqual(existing.brought.matchesUnrecordedBefore, r1.date, "the receipt's moment")
        let off = TodoistAccountMapping.plan(later, existing: existing, now: Date())
        XCTAssertEqual(off.tasks.map(\.title), ["Added since"], "his own, completed here, does not come back open")
        XCTAssertEqual(off.account?.alreadyThereThenTitles, ["Call the bank"])
        XCTAssertTrue(off.leftBehindText.contains("- Call the bank"))
        let on = TodoistAccountMapping.plan(later, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: true,
                                                                                           receiptURL: receiptURL),
                                            now: Date(), completed: listing([done("c1", "Old one", at: Date().addingTimeInterval(-86_400))]))
        XCTAssertEqual(on.completedReport?.openTasksNew, 1)
        XCTAssertEqual(on.completedReport?.openAlreadyThere, 1)
        // With no receipt, the earliest task the record names gives the same moment, to the millisecond a task.
        let fromRows = try XCTUnwrap(try TodoistImportLedger.load(at: ledgerURL).unrecordedMatchesBefore(in: context, receipts: []))
        XCTAssertLessThan(abs(fromRows.timeIntervalSince(r1.date)), 0.01)
        // The next run writes it down, so an Undo of the 0.9.21 receipt cannot lose it.
        try await run(off)
        let after = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(after.matchesUnrecordedBefore, r1.date)
        XCTAssertFalse(after.recordsMatches, "still a record 0.9.21 began")
        XCTAssertNil(try fetch(TaskItem.self).first { $0.title == "Call the bank" && !$0.isCompleted })
    }

    // Round 4b: on a 0.9.21 record, what a run brought and Undo took back comes again, however long ago Todoist made it,
    // even when the record's first run can no longer be found (the safe side holds everything else).
    func testWhatUndoTookBackComesAgainThoughMadeBeforeTheFirstRun() async throws {
        let work = Project(name: "Work")
        context.insert(work)
        context.insert(TaskItem(title: "Mine", project: work))
        try context.save()
        var old = item("t1", "Book the venue")
        old.addedAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400 * 30))
        var mine = item("t2", "Mine")
        mine.addedAt = old.addedAt
        let a = account([old, mine])
        let r1 = try await run(try plan(a, nil))
        var as0921 = TodoistImportLedger.load(at: ledgerURL)
        as0921.recordsMatches = false
        as0921.tasks.removeValue(forKey: "t2")
        try as0921.save(at: ledgerURL)
        try TodoistImporter.undo(r1, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertFalse(ledger.isEmpty, "his Group Work, matched by name, stays recorded")
        XCTAssertEqual(ledger.undoneTasks, ["t1"])
        let existing = try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, receiptURL: receiptURL)
        XCTAssertNil(existing.brought.matchesUnrecordedBefore, "every import undone: nothing is held back (brief 218; 0.9.23 held back whatever it did not name)")
        let p = TodoistAccountMapping.plan(a, existing: existing, now: Date())
        XCTAssertEqual(p.tasks.map(\.title), ["Book the venue"], "what Undo took back comes again")
        XCTAssertEqual(p.skipped.map(\.title), ["Mine"], "his own still matches by title")
    }

    // Round 4b, item 2: a kill between a batch's save and the record's write, A saved in that batch and B (same title,
    // same second) in a later batch never saved. The next run brings B; with both rows here and unrecorded, neither.
    func testAfterAKillEachUnrecordedRowStandsInForOneCompletion() async throws {
        let a = account([item("o1", "Open one")])
        try await run(try plan(a, nil))
        let at = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 86_400).rounded(.down))
        let both = listing([done("a", "Water the plants", project: "work", at: at),
                            done("b", "Water the plants", project: "home", at: at.addingTimeInterval(0.4))])
        try await run(try plan(a, both))
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Water the plants" }.count, 2)
        // Both rows here, neither recorded (the record's write was what the kill took): neither comes again.
        var ledger = TodoistImportLedger.load(at: ledgerURL)
        ledger.completions = [:]
        try ledger.save(at: ledgerURL)
        XCTAssertEqual(try plan(a, both).completed.count, 0)
        // Only A's row was saved; B's batch never was.
        for task in try fetch(TaskItem.self) where task.title == "Water the plants" && task.project?.name == "Home" { context.delete(task) }
        try context.save()
        let next = try plan(a, both)
        XCTAssertEqual(next.completedReport?.sameTitleAndMoment, 1)
        XCTAssertEqual(next.completed.map(\.projectName), ["Home"], "B comes")
    }

    // Round 5: on a 0.9.21 record of two runs the moment is the later run's (every 0.9.21 run matched by title and wrote
    // nothing down), by its receipt, or with no receipt by the earliest task that run made.
    func testA0921RecordOfTwoRunsTakesTheLaterRunsMoment() async throws {
        let a1 = account([item("t1", "Pay rent")])
        let first = try await run(try plan(a1, nil))
        var a2 = a1
        a2.items.append(item("t2", "Book flights"))
        try await Task.sleep(for: .seconds(1.1))
        let second = try await run(try plan(a2, nil))
        XCTAssertGreaterThan(second.date.timeIntervalSince(first.date), 1)
        var record = TodoistImportLedger.load(at: ledgerURL)
        record.recordsMatches = false
        record.matchesUnrecordedBefore = nil
        XCTAssertEqual(try record.unrecordedMatchesBefore(in: context, receipts: [first, second]), second.date)
        let fromRows = try XCTUnwrap(try record.unrecordedMatchesBefore(in: context, receipts: []))
        XCTAssertLessThan(abs(fromRows.timeIntervalSince(second.date)), 0.01, "the later run's earliest task")
    }
}

// MARK: - Round 3, item 6: what an import's saves tell the sync engine, on a store on disk

/// The supervisor's question from the data review: in the hosted in-memory container every save that inserts rows hints
/// "everything", 0.9.21's open import included. Is it so on a store on disk, opened as the app opens it on the engine
/// (`ModelContainerFactory.open`, no mirror), watched by the engine's own observer (`SyncSaveHintObserver`)? Nothing
/// under `Services/Sync*` is changed; this only watches. One line each ("188-HINTS …") for the report.
@MainActor
final class TodoistSaveHintsOnDiskTests: XCTestCase {
    private final class Seen: @unchecked Sendable {
        var hints: [String] = []
        var inserted = 0
        var insertedNotRegistered = 0
    }

    private struct Measured {
        var open: [String], completed: [String], undo: [String]
        var inserted: Int, insertedNotRegistered: Int
    }

    private func measure(onDisk: Bool) async throws -> Measured {
        let folder = FileManager.default.temporaryDirectory.appending(path: "todoist-188-hints-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let container: ModelContainer
        if onDisk {
            let opened = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList-r188-hints.store"),
                                                    useCloudKit: false)
            XCTAssertEqual(opened.outcome, .localOnly, "a store on disk")
            container = opened.container
        } else {
            container = ModelContainerFactory.preview()
        }
        let context = container.mainContext
        let receiptURL = folder.appending(path: "receipt.json"), ledgerURL = folder.appending(path: "ids.json")
        let now = Date()
        let account = try TodoistAccountFixture.account(now: now)
        let seen = Seen()
        let observer = SyncSaveHintObserver(container: container, deletions: SyncDeletionLog(ledger: nil)) { keys in
            seen.hints.append(keys.map { "\($0.count) keys" } ?? "everything")
        }
        // What the hint reads at didSave: whether each task the save inserted is registered in the saving context.
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            guard let saving = note.object as? ModelContext, saving === context else { return }
            let ids = (note.userInfo?[ModelContext.NotificationKey.insertedIdentifiers.rawValue] as? [PersistentIdentifier]) ?? []
            for id in ids where id.entityName == "TaskItem" {
                seen.inserted += 1
                if (saving.registeredModel(for: id) as TaskItem?) == nil { seen.insertedNotRegistered += 1 }
            }
        }
        defer {
            observer.stop()
            NotificationCenter.default.removeObserver(token)
        }
        func take() -> [String] {
            defer { seen.hints = [] }
            return seen.hints
        }
        // 0.9.21's open import of the bundled account, then 300 completed tasks (six batches), then their Undo.
        let first = TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL), now: now)
        _ = try await TodoistImporter.run(first, in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
        let open = take()
        let listing = TodoistCompletedScaleTests.listing(count: 300, now: now)
        let second = TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: true),
                                                now: now, completed: listing)
        let receipt = try await TodoistImporter.run(second, in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(receipt.madeCompletedIDs.count, 300)
        let completed = take()
        try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        let undo = take()
        return Measured(open: open, completed: completed, undo: undo, inserted: seen.inserted, insertedNotRegistered: seen.insertedNotRegistered)
    }

    /// What each "everything" costs the engine at George's size: a whole compare reads every record of the store first
    /// (`SwiftDataSyncStore.records()`, off the main actor). Read here three times on disk after 52 open and 5,000
    /// completed tasks (500 but in a whole run), with the saves of that import counted.
    func testItem6_WhatAWholeReadCostsAfterFiveThousandOnDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "todoist-188-whole-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let opened = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList-r188-whole.store"), useCloudKit: false)
        let container = opened.container, context = container.mainContext
        let receiptURL = folder.appending(path: "receipt.json"), ledgerURL = folder.appending(path: "ids.json")
        let now = Date()
        let account = try TodoistAccountFixture.account(now: now)
        _ = try await TodoistImporter.run(TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL), now: now),
                                          in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
        final class Count: @unchecked Sendable { var everything = 0, keyed = 0 }
        let count = Count()
        let observer = SyncSaveHintObserver(container: container, deletions: SyncDeletionLog(ledger: nil)) { keys in
            if keys == nil { count.everything += 1 } else { count.keyed += 1 }
        }
        let plan = TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: true),
                                              now: now, completed: TodoistCompletedScaleTests.listing(count: TestDepth.of(500, whole: 5_000), now: now))
        _ = try await TodoistImporter.run(plan, in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
        observer.stop()
        let store = SwiftDataSyncStore(container: container)
        var seconds: [Double] = []
        var read = 0
        for _ in 0..<3 {
            let start = Date()
            read = try await store.records().count
            seconds.append(Date().timeIntervalSince(start))
        }
        print("188-HINTS whole read on disk: \(plan.completed.count) completed imported in \(count.everything + count.keyed) saves, \(count.everything) of them 'everything'; one whole read of \(read) records took \(seconds.map { String(format: "%.2f s", $0) })")
        XCTAssertEqual(count.everything + count.keyed, TestDepth.of(10, whole: 100))
    }

    func testItem6_WhatAnImportsSavesTellTheEngineOnDiskAndInMemory() async throws {
        for onDisk in [true, false] {
            let m = try await measure(onDisk: onDisk)
            print("188-HINTS \(onDisk ? "on disk" : "in memory"): open import \(m.open); completed import \(m.completed); its Undo \(m.undo); tasks inserted \(m.inserted), not registered at didSave \(m.insertedNotRegistered)")
            XCTAssertFalse(m.undo.contains("everything"), "Undo names its keys (\(onDisk ? "on disk" : "in memory"))")
        }
    }
}

// MARK: - The data reviewer's second reading (brief 188, round 4b): George's road through the engine, kept in the suite

/// George's road through the app's own engine on a pretend iCloud: his 0.9.21 import on the Mac, his day on both
/// devices, the completed-only run with syncs racing its batches, the phone after it, and Undo.
@MainActor
final class Review188EngineTests: XCTestCase {
    typealias Device = SyncEngineTwoDeviceTests.Device
    typealias A = TodoistAccount
    private var cloud: FakeCloud!
    private var devices: [Device] = []
    private var folder: URL!
    private var receiptURL: URL!
    private var ledgerURL: URL!

    override func setUp() async throws {
        cloud = FakeCloud()
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-rev188-engine-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
        cloud = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func device(_ name: String) async -> Device {
        let d = Device(name, cloud: cloud)
        devices.append(d)
        await d.start()
        return d
    }

    private func item(_ id: String, _ content: String, project: String = "work", labels: [String] = [], due: A.Due? = nil) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: content)
        item.labels = labels
        item.due = due
        return item
    }

    private func account() -> A {
        var a = A()
        a.user = A.User(id: "me", inboxProjectID: "inbox")
        a.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                      A.Project(id: "work", name: "Work", childOrder: 1), A.Project(id: "home", name: "Home", childOrder: 2)]
        a.items = [item("t-call", "Call the bank"), item("t-memo", "Draft memo"), item("t-paint", "Buy paint", project: "home"),
                   item("t-water", "Water the plants", project: "home",
                        due: A.Due(date: "2026-11-30", string: "every 3 days", lang: "en", isRecurring: true)),
                   item("t-gone", "Old errand", project: "home")]
        a.labels = [A.Label(id: "l1", name: "Focus"), A.Label(id: "l2", name: "Errands")]
        return a
    }

    private func plan(_ a: A, on context: ModelContext, completed: TodoistCompletedListing?) throws -> TodoistPlan {
        TodoistAccountMapping.plan(a, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil),
                                   now: Date(), completed: completed)
    }

    private func run(_ plan: TodoistPlan, on context: ModelContext) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: Date(), backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
    }

    /// Every task, Group and label a device holds, by id.
    private func store(_ context: ModelContext) throws -> [UUID: String] {
        var out: [UUID: String] = [:]
        func ms(_ d: Date?) -> String { d.map { String(Int64(($0.timeIntervalSince1970 * 1000).rounded())) } ?? "-" }
        for t in try context.fetch(FetchDescriptor<TaskItem>()) {
            let fields: [String] = [t.title, t.notes, "\(t.isCompleted)", ms(t.completedAt), ms(t.dueDate), t.recurrence ?? "-",
                                    "\(t.priority)", t.project?.id.uuidString ?? "-",
                                    (t.labels ?? []).map(\.id.uuidString).sorted().joined(separator: ","),
                                    t.parent?.id.uuidString ?? "-", ms(t.createdAt)]
            out[t.id] = fields.joined(separator: "|")
        }
        for p in try context.fetch(FetchDescriptor<Project>()) { out[p.id] = "Group|" + p.name }
        for l in try context.fetch(FetchDescriptor<TaskLabel>()) { out[l.id] = "Label|" + l.name }
        return out
    }

    private func task(_ title: String, in context: ModelContext) throws -> TaskItem {
        try XCTUnwrap(try context.fetch(FetchDescriptor<TaskItem>()).first { $0.title == title }, title)
    }

    private func entry(_ item: A.Item, at moment: Date) -> TodoistCompletedEntry {
        var item = item
        item.checked = true
        return TodoistCompletedEntry(item: item, completedAtText: TodoistCompleted.queryText(moment), completedAt: moment)
    }

    func testGeorgesRoadFrom0921ThroughTheEngine() async throws {
        let mac = await device("Mac"), phone = await device("Phone")
        // Before 0.9.21: his own Group Work holding his own "Call the bank".
        let work = Project(name: "Work")
        mac.context.insert(work)
        mac.context.insert(TaskItem(title: "Call the bank", project: work))
        try mac.save()
        let a = account()
        let r1 = try await run(try plan(a, on: mac.context, completed: nil), on: mac.context)
        XCTAssertEqual(r1.taskIDs.count, 4, "Call the bank was matched by title and Group")
        // His record is 0.9.21's: it never held a title match.
        var as0921 = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertNotNil(as0921.tasks.removeValue(forKey: "t-call"))
        as0921.recordsMatches = false // nor the mark 0.9.22 writes on a record it begins (round 4b)
        try as0921.save(at: ledgerURL)
        try await mac.sync()
        try await phone.sync()

        // His day. On the phone: completes his own "Call the bank" and the imported "Buy paint"; deletes the Group Home
        // and the label Errands. On the Mac: renames the memo and rolls the repeat over.
        TaskActions.toggleCompletion(try task("Call the bank", in: phone.context), in: phone.context, now: Date())
        TaskActions.toggleCompletion(try task("Buy paint", in: phone.context), in: phone.context, now: Date())
        for g in try phone.context.fetch(FetchDescriptor<Project>()) where g.name == "Home" { phone.context.delete(g) }
        for l in try phone.context.fetch(FetchDescriptor<TaskLabel>()) where l.name == "Errands" { phone.context.delete(l) }
        try phone.save()
        try await phone.sync()
        try await mac.sync()
        try task("Draft memo", in: mac.context).title = "Draft the memo"
        try mac.save()
        TaskActions.toggleCompletion(try task("Water the plants", in: mac.context), in: mac.context, now: Date())
        try await mac.sync()
        try await phone.sync()
        let afterHisDay = try store(mac.context)
        XCTAssertEqual(try store(phone.context), afterHisDay, "setup: both devices hold his day")
        let openBefore = Set(try mac.context.fetch(FetchDescriptor<TaskItem>()).filter { !$0.isCompleted }.map(\.id))

        // The listing: 3 completions of the open repeat; 140 plain ones across Work, the deleted Home and a project
        // started in Todoist since, half wearing Focus and the deleted Errands; the paint, brought open and completed there.
        var listing = TodoistCompletedListing()
        let base = Date().addingTimeInterval(-86_400 * 200)
        for n in 0..<3 {
            listing.add(entry(item("t-water", "Water the plants", project: "home"), at: base.addingTimeInterval(Double(n) * 3 * 86_400)))
        }
        let projects = ["work", "home", "new"]
        for n in 0..<140 {
            let labels: [String] = n % 2 == 0 ? ["Focus", "Errands"] : []
            listing.add(entry(item("c\(n)", "Done \(n)", project: projects[n % 3], labels: labels),
                              at: base.addingTimeInterval(Double(n) * 3_600 + 0.25)))
        }
        listing.add(entry(item("t-paint", "Buy paint", project: "home"), at: Date().addingTimeInterval(-3_600)))
        var withNew = a
        withNew.projects.append(A.Project(id: "new", name: "Started since", childOrder: 3))
        withNew.items.append(item("t-later", "Added in Todoist since", project: "new"))

        let p2 = try plan(withNew, on: mac.context, completed: listing)
        print("R188-ROAD plan: open \(p2.taskCount), completed \(p2.completed.count), groups \(p2.groupsToMake), labels \(p2.labelsToMake), button \(TodoistImportCard.confirmTitle(p2)), titleMatches \(p2.titleMatches), lines \(p2.completedNotes)")
        XCTAssertEqual(p2.taskCount, 0)
        XCTAssertEqual(p2.completed.count, 143)

        // The import, with "sync now" racing its batches.
        let racing = Task { @MainActor in
            for _ in 0..<12 {
                try? await mac.engine.core.syncNow()
                await Task.yield()
            }
        }
        let r2 = try await run(p2, on: mac.context)
        await racing.value
        try await mac.sync()
        try await phone.sync()
        try await mac.sync()
        try await phone.sync()

        let macNow = try store(mac.context)
        XCTAssertEqual(try store(phone.context), macNow, "the phone holds what the Mac holds, field for field")
        for (id, row) in afterHisDay { XCTAssertEqual(macNow[id], row, "a row of his changed: \(row.prefix(50))") }
        XCTAssertEqual(Set(macNow.keys).subtracting(afterHisDay.keys), Set(r2.madeCompletedIDs), "only the completed tasks were added")
        let openAfter = Set(try mac.context.fetch(FetchDescriptor<TaskItem>()).filter { !$0.isCompleted }.map(\.id))
        XCTAssertEqual(openAfter, openBefore, "no task is open that was not, and none closed")
        let made = Set(r2.madeCompletedIDs)
        let done = try mac.context.fetch(FetchDescriptor<TaskItem>()).filter { made.contains($0.id) }
        XCTAssertFalse(done.contains { $0.title == "Buy paint" }, "the paint is not doubled")
        XCTAssertEqual(done.filter { $0.title == "Water the plants" }.count, 3)
        XCTAssertTrue(done.allSatisfy { $0.recurrence == nil && $0.isCompleted })
        XCTAssertFalse(try mac.context.fetch(FetchDescriptor<Project>()).contains { $0.name == "Home" || $0.name == "Started since" })
        XCTAssertFalse(try mac.context.fetch(FetchDescriptor<TaskLabel>()).contains { $0.name == "Errands" })
        let homeOne = try XCTUnwrap(done.first { $0.title == "Done 1" })
        XCTAssertNil(homeOne.project)
        XCTAssertTrue(homeOne.notes.hasPrefix("Was in: Home"), homeOne.notes)
        let workOne = try XCTUnwrap(done.first { $0.title == "Done 0" })
        XCTAssertEqual(workOne.project?.name, "Work")
        XCTAssertEqual((workOne.labels ?? []).map(\.name), ["Focus"])
        XCTAssertTrue(workOne.notes.contains("Labels in Todoist: Errands"), workOne.notes)

        // iCloud holds no live record pointing at one it does not hold, and both devices say synced.
        let all = await cloud.records()
        let live = all.filter { !$0.record.isDeleted }
        let names = Set(live.map(\.record.key.name))
        let tombstones = Set(all.filter(\.record.isDeleted).map(\.record.key.name))
        let madeNames = Set(r2.madeCompletedIDs.map(\.uuidString))
        let titles = Dictionary(try mac.context.fetch(FetchDescriptor<TaskItem>()).map { ($0.id.uuidString, $0.title) }) { a, _ in a }
        for record in live {
            for (field, value) in record.record.fields {
                var targets: [String] = []
                switch value {
                case .reference(let name): targets = [name]
                case .referenceList(let list): targets = list
                default: break
                }
                for name in targets where !names.contains(name) {
                    let who = record.record.key.name
                    print("R188-DANGLING \(titles[who] ?? who) \(field) → \(tombstones.contains(name) ? "a tombstone" : "nothing") (made by the completed run: \(madeNames.contains(who)))")
                    XCTAssertFalse(madeNames.contains(who), "a completed task of the run points at a record iCloud does not hold")
                    XCTAssertTrue(tombstones.contains(name), "\(who) \(field) points at nothing at all")
                }
            }
        }
        XCTAssertEqual(live.filter { $0.record.key.type == "TaskItem" }.count, try mac.context.fetch(FetchDescriptor<TaskItem>()).count)
        let sMac = await mac.status, sPhone = await phone.status
        XCTAssertTrue(sMac.isSynced, "\(sMac)")
        XCTAssertTrue(sPhone.isSynced, "\(sPhone)")

        // What the switch off would bring now, beside what the line counted as new in Todoist.
        let off = try plan(withNew, on: mac.context, completed: nil)
        print("R188-ROAD switch off would bring: \(off.tasks.map(\.title)) groups \(off.groupsToMake) labels \(off.labelsToMake); the line counted \(p2.completedReport?.openTasksNew ?? -1) open")
        XCTAssertFalse(off.tasks.contains { $0.title == "Call the bank" }, "his own, completed here, would come back open with the switch off")

        // Undo of the completed run on the Mac; the phone follows.
        try TodoistImporter.undo(r2, in: mac.context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        try await mac.sync()
        try await phone.sync()
        try await mac.sync()
        XCTAssertEqual(try store(mac.context), afterHisDay, "Undo leaves his day exactly")
        XCTAssertEqual(try store(phone.context), afterHisDay, "and so does the phone")
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL), [r1])
    }
}

// MARK: - The data reviewer's third reading (brief 188, round 5), kept in the suite

extension Review188AppTests {
    private func dated(_ item: A.Item, _ at: Date) -> A.Item {
        var item = item
        item.addedAt = ISO8601DateFormatter().string(from: at)
        return item
    }

    /// Make the record look as 0.9.21 left it: no mark, no title match written.
    private func as0921(removing ids: [String]) throws {
        var record = TodoistImportLedger.load(at: ledgerURL)
        record.recordsMatches = false
        record.matchesUnrecordedBefore = nil
        for id in ids { record.tasks.removeValue(forKey: id) }
        try record.save(at: ledgerURL)
    }

    private func planHere(_ a: A, _ completed: TodoistCompletedListing?) throws -> TodoistPlan {
        TodoistAccountMapping.plan(a, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil,
                                                                             receiptURL: receiptURL),
                                   now: Date(), completed: completed)
    }

    // George's road with Todoist's dates: switch on, then off.
    func testRound3_GeorgesRoadWithTodoistsDatesSwitchOnThenOff() async throws {
        let work = Project(name: "Work")
        context.insert(work)
        let call = TaskItem(title: "Call the bank", project: work)
        context.insert(call)
        let fern = TaskItem(title: "Water the fern", project: work)
        context.insert(fern)
        try context.save()
        let monthAgo = Date().addingTimeInterval(-86_400 * 30)
        var a = account([dated(item("t-call", "Call the bank"), monthAgo), dated(item("t-memo", "Draft memo"), monthAgo)])
        let r1 = try await run(try planHere(a, nil))
        XCTAssertEqual(r1.taskIDs.count, 1)
        try as0921(removing: ["t-call"])
        TaskActions.toggleCompletion(call, in: context, now: Date())
        // In Todoist since: a new task; one of the same title and Group as his open fern; one completed long before the
        // first import and reopened since.
        a.items.append(dated(item("t-new", "Added in Todoist since"), Date().addingTimeInterval(60)))
        a.items.append(dated(item("t-fern", "Water the fern"), Date().addingTimeInterval(60)))
        a.items.append(dated(item("t-reopened", "Reopened in Todoist"), Date().addingTimeInterval(-86_400 * 365)))

        let on = try planHere(a, listing([done("c1", "Old one", at: Date().addingTimeInterval(-86_400 * 40))]))
        print("R188-R3 on: tasks \(on.tasks.map(\.title)) new \(on.completedReport?.openTasksNew ?? -1) there \(on.completedReport?.openAlreadyThere ?? -1) matches \(on.titleMatches.keys.sorted()) lines \(on.completedNotes)")
        XCTAssertEqual(on.tasks, [])
        XCTAssertEqual(on.completedReport?.openTasksNew, 1, "only the task added since")
        XCTAssertEqual(on.completedReport?.openAlreadyThere, 2, "his completed bank, and the reopened one (held: the safe side)")
        XCTAssertEqual(Set(on.titleMatches.keys), ["t-fern"], "the fern added since is his, by title and Group")
        try await run(on)

        let off = try planHere(a, nil)
        print("R188-R3 off: tasks \(off.tasks.map(\.title)) there \(off.account?.alreadyThereThenTitles ?? []) notes \(off.accountNotes)")
        XCTAssertEqual(off.tasks.map(\.title), ["Added in Todoist since"])
        let r3 = try await run(off)
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Call the bank" }.map(\.isCompleted), [true], "his, once, completed")
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Water the fern" }.count, 1)
        XCTAssertNil(try fetch(TaskItem.self).first { $0.title == "Reopened in Todoist" })
        try TodoistImporter.undo(r3, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertNil(try fetch(TaskItem.self).first { $0.title == "Added in Todoist since" })
        XCTAssertEqual(try planHere(a, nil).tasks.map(\.title), ["Added in Todoist since"], "what Undo took comes again")
    }

    // Two connections with 0.9.21: the second matched a task Todoist made between the two to one of his by title.
    func testRound3_AMatchMadeBy0921sSecondConnectionStaysInTodoist() async throws {
        let monthAgo = Date().addingTimeInterval(-86_400 * 30)
        var a = account([dated(item("t1", "Pay rent"), monthAgo)])
        let first = try await run(try planHere(a, nil))
        try as0921(removing: [])
        try await Task.sleep(for: .seconds(2.5))
        // Between the two: "Call mom" made in Todoist, and his own in Work here.
        let work = try XCTUnwrap(try fetch(Project.self).first { $0.name == "Work" })
        let his = TaskItem(title: "Call mom", project: work)
        context.insert(his)
        try context.save()
        a.items.append(dated(item("t2", "Call mom"), Date().addingTimeInterval(-0.5)))
        a.items.append(dated(item("t3", "Book flights"), Date().addingTimeInterval(-0.5)))
        try await Task.sleep(for: .seconds(1.2))
        let second = try await run(try planHere(a, nil))
        XCTAssertEqual(second.taskIDs.count, 1, "Book flights; Call mom matched his")
        XCTAssertGreaterThan(second.date, first.date)
        try as0921(removing: ["t2"])
        TaskActions.toggleCompletion(his, in: context, now: Date())
        let off = try planHere(a, nil)
        print("R188-R3 two runs: moment \(String(describing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, receiptURL: receiptURL).brought.matchesUnrecordedBefore)) first \(first.date) second \(second.date) off \(off.tasks.map(\.title))")
        XCTAssertFalse(off.tasks.contains { $0.title == "Call mom" }, "his own, completed here, comes back open")
    }

    // Fourth reading: a task made in Todoist between two 0.9.21 runs and matched to nothing. The second run brought it,
    // so it is named; held only where that run did not bring it (here: it stopped before it), and then listed.
    func testRound4_ATaskMadeBetweenTwo0921RunsAndMatchedToNothing() async throws {
        let monthAgo = Date().addingTimeInterval(-86_400 * 30)
        var a = account([dated(item("t1", "Pay rent"), monthAgo)])
        _ = try await run(try planHere(a, nil))
        try as0921(removing: [])
        try await Task.sleep(for: .seconds(2.5))
        a.items.append(dated(item("t4", "Renew the passport"), Date().addingTimeInterval(-0.5)))
        try await Task.sleep(for: .seconds(1.2))
        let second = try await run(try planHere(a, nil))
        XCTAssertEqual(second.taskIDs.count, 1, "the second 0.9.21 run brought it")
        try as0921(removing: [])
        let off = try planHere(a, nil)
        XCTAssertEqual(off.tasks.map(\.title), [], "named, so already here: not held, not twice")
        XCTAssertEqual(off.account?.alreadyThereThen ?? 0, 0)
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Renew the passport" }.count, 1)

        // The same, with the second run stopped before it: its rest is held, and listed for him.
        try TodoistImporter.undo(second, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        var b = a
        b.items.append(dated(item("t5", "Book the dentist"), Date().addingTimeInterval(-0.4)))
        var many: [A.Item] = []
        for n in 0..<60 { many.append(dated(item("m\(n)", "Bulk \(n)"), Date().addingTimeInterval(-0.3))) }
        b.items += many
        try await Task.sleep(for: .seconds(1.2))
        var saves = 0
        do {
            _ = try await TodoistImporter.run(try planHere(b, nil), in: context, now: Date(), backup: { _ in }, receiptURL: receiptURL,
                                              ledgerURL: ledgerURL) { ctx in
                saves += 1
                if saves == 2 { throw CocoaError(.fileWriteOutOfSpace) }
                try ctx.save()
            }
        } catch is TodoistImporter.Stopped {}
        try as0921(removing: [])
        let rest = try planHere(b, nil)
        print("R188-R4 stopped rest: brought \(rest.tasks.count), held \(rest.account?.alreadyThereThen ?? -1), copy lists them: \(rest.leftBehindText.contains("not brought (add one by hand"))")
        XCTAssertEqual(rest.tasks.map(\.title), ["Renew the passport"], "only the one Undo took back comes; the stopped run's rest is held")
        XCTAssertEqual(rest.account?.alreadyThereThen, 11)
        XCTAssertTrue(rest.leftBehindText.contains("not brought (add one by hand if you want it):"), rest.leftBehindText)
    }
}
