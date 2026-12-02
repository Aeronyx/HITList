import XCTest
import HITListCore
@testable import HITList

/// Brief 187, rules 1 to 4: the read from Todoist's API, proved with a stubbed `URLProtocol` (no session here ever reaches
/// Todoist). The token goes only to api.todoist.com, over HTTPS, in the Authorization header, for a read; it is in no
/// log line and no error's text; each failure has one plain sentence; a redirect is refused.
final class TodoistAPIClientTests: XCTestCase {
    static let token = "0123456789abcdef0123456789abcdef-test-token"

    override func setUp() {
        StubTodoist.reset()
    }

    override func tearDown() {
        StubTodoist.reset()
    }

    private func client(_ lines: LogLines) -> TodoistAPIClient {
        TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { lines.append($0) })
    }

    private func read(_ lines: LogLines = LogLines(), token: String = token) async throws -> TodoistAccount {
        try await client(lines).readAccount(token: token)
    }

    private func assertFails(_ expected: TodoistAPIError, file: StaticString = #filePath, line: UInt = #line) async {
        let lines = LogLines()
        do {
            _ = try await read(lines)
            XCTFail("the read worked", file: file, line: line)
        } catch let error as TodoistAPIError {
            XCTAssertEqual(error, expected, file: file, line: line)
            XCTAssertFalse((error.errorDescription ?? "").contains(Self.token), file: file, line: line)
        } catch {
            XCTFail("\(error)", file: file, line: line)
        }
        XCTAssertFalse(lines.all.contains { $0.contains(Self.token) }, "the token is in a log line", file: file, line: line)
    }

    // Rule 1 and 2: one read of the sync endpoint and the archived listing, the token only in the header.
    func testTheReadIsTheDocumentedSyncAndNothingElse() async throws {
        StubTodoist.answer = { request in
            if request.url?.path == "/api/v1/projects/archived" { return (200, Data(TodoistAccountFixture.archivedPage.utf8)) }
            return (200, Data(TodoistAccountReadTestsJSON.small.utf8))
        }
        let lines = LogLines()
        let account = try await read(lines)
        XCTAssertEqual(account.items.map(\.content), ["Ship it"])
        XCTAssertEqual(account.archivedProjects, ["p-2019": "2019 Taxes"])

        let requests = StubTodoist.requests
        XCTAssertEqual(requests.count, 3, "the full read, the read to catch up, the archived listing")
        let sync = requests[0]
        XCTAssertEqual(sync.url?.absoluteString, "https://api.todoist.com/api/v1/sync")
        XCTAssertEqual(sync.httpMethod, "POST")
        XCTAssertEqual(sync.value(forHTTPHeaderField: "Authorization"), "Bearer \(Self.token)")
        XCTAssertEqual(sync.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        let body = StubTodoist.body(of: sync)
        XCTAssertTrue(body.contains("sync_token=%2A"), body)
        XCTAssertTrue(body.contains("resource_types=%5B%22user%22%2C%22projects%22"), body)
        XCTAssertTrue(body.contains("reminders_location"), body)
        XCTAssertFalse(body.contains("commands"), "HITList never writes to Todoist")
        XCTAssertFalse(body.contains(Self.token), "the token is in the header only")
        XCTAssertTrue(body.contains("workspace_filters"), "a workspace's filters are asked for (round 2, API review 8)")
        // Round 2 (API review 2): one more read at once, with the token the full read returned.
        let again = requests[1]
        XCTAssertEqual(again.url?.absoluteString, "https://api.todoist.com/api/v1/sync")
        XCTAssertEqual(again.value(forHTTPHeaderField: "Authorization"), "Bearer \(Self.token)")
        let againBody = StubTodoist.body(of: again)
        XCTAssertTrue(againBody.hasSuffix("&sync_token=x"), againBody)
        XCTAssertFalse(againBody.contains("commands"))
        XCTAssertEqual(account.caughtUp, true)
        let archived = requests[2]
        XCTAssertEqual(archived.httpMethod, "GET")
        XCTAssertEqual(archived.url?.host, "api.todoist.com")
        XCTAssertEqual(archived.url?.path, "/api/v1/projects/archived")
        XCTAssertEqual(archived.url?.query, "limit=200")
        XCTAssertEqual(archived.value(forHTTPHeaderField: "Authorization"), "Bearer \(Self.token)")
        for request in requests {
            XCTAssertEqual(request.url?.scheme, "https")
            XCTAssertFalse(request.url?.absoluteString.contains(Self.token) ?? true, "never in an address")
        }
        XCTAssertFalse(lines.all.isEmpty)
        XCTAssertFalse(lines.all.contains { $0.contains(Self.token) }, "the token is in a log line")
    }

    func testTheArchivedListingIsReadPageByPageAndItsFailingStopsNothing() async throws {
        StubTodoist.answer = { request in
            guard request.url?.path == "/api/v1/projects/archived" else { return (200, Data(TodoistAccountReadTestsJSON.small.utf8)) }
            if request.url?.query?.contains("cursor=next.page") == true {
                return (200, Data(#"{"results":[{"id":"a2","name":"Second page"}],"next_cursor":null}"#.utf8))
            }
            return (200, Data(#"{"results":[{"id":"a1","name":"First page"}],"next_cursor":"next.page"}"#.utf8))
        }
        let account = try await read()
        XCTAssertEqual(Set(account.archivedProjects.values), ["First page", "Second page"])
        XCTAssertTrue(account.archivedCounted)

        StubTodoist.reset()
        StubTodoist.answer = { request in
            request.url?.path == "/api/v1/projects/archived" ? (500, Data("oops".utf8)) : (200, Data(TodoistAccountReadTestsJSON.small.utf8))
        }
        let partly = try await read()
        XCTAssertEqual(partly.items.count, 1, "the account was read")
        XCTAssertFalse(partly.archivedCounted, "the preview says the archived projects could not be counted")
    }

    // Rule 3: each failure in one plain sentence.
    func testAWrongTokenNoNetworkTooManyRequestsAServerErrorAndAnAnswerNotTodoists() async {
        StubTodoist.answer = { _ in (401, Data(#"{"error":"Invalid token"}"#.utf8)) }
        await assertFails(.wrongToken)
        StubTodoist.answer = { _ in (403, Data()) }
        await assertFails(.forbidden)
        StubTodoist.answer = { _ in (429, Data(#"{"error_extra":{"retry_after":30}}"#.utf8)) }
        await assertFails(.tooManyRequests)
        StubTodoist.answer = { _ in (503, Data()) }
        await assertFails(.serverError)
        StubTodoist.answer = { _ in (200, Data("<html>Captive portal</html>".utf8)) }
        await assertFails(.notTodoist)
        StubTodoist.answer = { _ in (200, Data(#"{"sync_token":"x"}"#.utf8)) }
        await assertFails(.notTodoist)
        StubTodoist.answer = { _ in (418, Data()) }
        await assertFails(.notTodoist)
        StubTodoist.failure = URLError(.notConnectedToInternet)
        await assertFails(.noNetwork)
        StubTodoist.failure = URLError(.timedOut)
        await assertFails(.noNetwork)
        StubTodoist.failure = URLError(.serverCertificateUntrusted)
        await assertFails(.notTodoist)
    }

    func testEachSentenceIsPlainAndCarriesNothingOfTheRequest() {
        let all: [TodoistAPIError] = [.noToken, .wrongToken, .forbidden, .noNetwork, .tooManyRequests, .serverError, .notTodoist]
        for error in all {
            let words = error.errorDescription ?? ""
            XCTAssertFalse(words.isEmpty)
            XCTAssertTrue(words.hasSuffix("."), words)
            XCTAssertFalse(words.contains("http"), words)
            XCTAssertFalse(words.contains("Bearer"), words)
        }
        XCTAssertEqual(TodoistAPIError.wrongToken.errorDescription,
                       "Todoist did not accept that token. Copy it again from Todoist’s Settings → Integrations → Developer.")
        // Round 2 (API review 12): a 403 is "forbidden", which the documentation does not tie to the token.
        XCTAssertFalse((TodoistAPIError.forbidden.errorDescription ?? "").localizedCaseInsensitiveContains("token"))
    }

    // Round 2 (API review 2): what changed in Todoist between the full read and now is merged by id.
    func testTheReadToCatchUpIsMergedByID() async throws {
        StubTodoist.answer = { request in
            if request.url?.path == "/api/v1/projects/archived" { return (200, Data(#"{"results":[],"next_cursor":null}"#.utf8)) }
            if StubTodoist.body(of: request).contains("sync_token=%2A") {
                return (200, Data(#"""
                {"sync_token":"first","full_sync":true,"projects":[{"id":"p1","name":"Inbox","inbox_project":true}],
                 "items":[{"id":"i1","project_id":"p1","content":"Ship it"},{"id":"i2","project_id":"p1","content":"Completed a minute ago"}]}
                """#.utf8))
            }
            return (200, Data(#"""
            {"sync_token":"second","full_sync":false,
             "items":[{"id":"i2","project_id":"p1","content":"Completed a minute ago","checked":true},
                      {"id":"i3","project_id":"p1","content":"Added a minute ago"}]}
            """#.utf8))
        }
        let account = try await read()
        XCTAssertEqual(account.caughtUp, true)
        XCTAssertEqual(account.syncToken, "second")
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting())
        XCTAssertEqual(plan.tasks.map(\.title), ["Ship it", "Added a minute ago"])
    }

    func testAReadToCatchUpThatFailsIsSaidAndStopsNothing() async throws {
        StubTodoist.answer = { request in
            if request.url?.path == "/api/v1/projects/archived" { return (200, Data(#"{"results":[],"next_cursor":null}"#.utf8)) }
            return StubTodoist.body(of: request).contains("sync_token=%2A") ? (200, Data(TodoistAccountReadTestsJSON.small.utf8)) : (503, Data())
        }
        let account = try await read()
        XCTAssertEqual(account.items.map(\.content), ["Ship it"])
        XCTAssertEqual(account.caughtUp, false)
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting())
        XCTAssertEqual(plan.accountNotes.first?.hasPrefix("Todoist did not answer a second read to catch up"), true)
    }

    // Round 2 (API review 12): an archived listing that stops at its last page read says so.
    func testAnArchivedListingLongerThanHITListReadsIsSaid() async throws {
        StubTodoist.answer = { request in
            guard request.url?.path == "/api/v1/projects/archived" else { return (200, Data(TodoistAccountReadTestsJSON.small.utf8)) }
            let n = StubTodoist.requests.filter { $0.url?.path == "/api/v1/projects/archived" }.count
            return (200, Data(#"{"results":[{"id":"a\#(n)","name":"Archived \#(n)"}],"next_cursor":"more"}"#.utf8))
        }
        let account = try await read()
        XCTAssertEqual(account.archivedProjects.count, TodoistAPIClient.archivedPages)
        XCTAssertTrue(account.archivedTruncated)
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting())
        XCTAssertTrue(plan.accountNotes.contains("Todoist listed more archived projects than HITList reads; only the first were counted."))
    }

    func testARedirectIsRefusedSoTheTokenNeverFollowsIt() async {
        StubTodoist.answer = { _ in (302, Data()) }
        StubTodoist.redirectTo = URL(string: "https://example.com/elsewhere")
        await assertFails(.notTodoist)
        XCTAssertTrue(StubTodoist.requests.allSatisfy { $0.url?.host == "api.todoist.com" },
                      "\(StubTodoist.requests.map { $0.url?.absoluteString ?? "" })")
    }

    func testNoTokenOrOneAHeaderCannotCarryIsNotSent() async {
        do { _ = try await read(token: "  \n ") ; XCTFail() } catch { XCTAssertEqual(error as? TodoistAPIError, .noToken) }
        do { _ = try await read(token: "abc def") ; XCTFail() } catch { XCTAssertEqual(error as? TodoistAPIError, .wrongToken) }
        do { _ = try await read(token: "abc\r\nX-Evil: 1") ; XCTFail() } catch { XCTAssertEqual(error as? TodoistAPIError, .wrongToken) }
        XCTAssertEqual(StubTodoist.requests.count, 0, "nothing left the device")
        XCTAssertEqual(TodoistAPIClient.cleaned("  abc123\n"), "abc123", "a pasted token's spaces and line break go")
    }

    func testTheSessionKeepsNothingOnDisk() {
        let configuration = TodoistAPIClient.makeSession().configuration
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertNil(configuration.urlCredentialStorage, "an ephemeral session: no credential store")
        XCTAssertEqual(configuration.requestCachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
    }

    func testTheFixtureStandInAnswersAsTodoistAndOnlyInsideTheApp() async throws {
        let fixture = FixtureURLProtocol.client
        let account = try await fixture.readAccount(token: "anything")
        XCTAssertEqual(account.items.count, 59, "60 items, one that cannot be read (the deleted and completed ones are read, then left by the mapping)")
        XCTAssertEqual(account.caughtUp, true, "the stand-in answers the read to catch up: nothing changed")
        XCTAssertEqual(account.filters.filter(\.isWorkspace).map(\.name), ["Launch this week"])
        XCTAssertEqual(account.unread, ["tasks": 1, "reminders": 1])
        XCTAssertEqual(account.archivedProjects["p-2019"], "2019 Taxes")
        do { _ = try await fixture.readAccount(token: "wrong"); XCTFail() } catch { XCTAssertEqual(error as? TodoistAPIError, .wrongToken) }
        do { _ = try await fixture.readAccount(token: "offline"); XCTFail() } catch { XCTAssertEqual(error as? TodoistAPIError, .noNetwork) }
    }
}

/// A small sync answer for the client's tests.
enum TodoistAccountReadTestsJSON {
    static let small = #"""
    {"sync_token":"x","full_sync":true,"user":{"id":"u1","token":"0123456789abcdef0123456789abcdef-test-token"},
     "projects":[{"id":"p1","name":"Inbox","inbox_project":true}],
     "items":[{"id":"i1","project_id":"p1","content":"Ship it"}]}
    """#
}

/// Log lines the client wrote, gathered from whatever thread wrote them.
final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}

/// Stands in for api.todoist.com (and any other address): records each request and answers as told.
final class StubTodoist: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _requests: [URLRequest] = []
    nonisolated(unsafe) private static var _answer: (@Sendable (URLRequest) -> (Int, Data))?
    nonisolated(unsafe) private static var _failure: Error?
    nonisolated(unsafe) private static var _redirect: URL?
    nonisolated(unsafe) private static var _headers: (@Sendable (URLRequest) -> [String: String])?

    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    /// Brief 188: headers an answer carries besides its type (`Retry-After`).
    static var headers: (@Sendable (URLRequest) -> [String: String])? {
        get { lock.lock(); defer { lock.unlock() }; return _headers }
        set { lock.lock(); _headers = newValue; lock.unlock() }
    }
    static var answer: (@Sendable (URLRequest) -> (Int, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return _answer }
        set { lock.lock(); _answer = newValue; lock.unlock() }
    }
    static var failure: Error? {
        get { lock.lock(); defer { lock.unlock() }; return _failure }
        set { lock.lock(); _failure = newValue; lock.unlock() }
    }
    static var redirectTo: URL? {
        get { lock.lock(); defer { lock.unlock() }; return _redirect }
        set { lock.lock(); _redirect = newValue; lock.unlock() }
    }

    static func reset() {
        lock.lock()
        _requests = []
        _answer = nil
        _failure = nil
        _redirect = nil
        _headers = nil
        lock.unlock()
    }

    /// A request's body: URLProtocol is often handed it as a stream.
    static func body(of request: URLRequest) -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return String(decoding: data, as: UTF8.self)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var copy = request
        if copy.httpBody == nil, copy.httpBodyStream != nil { copy.httpBody = Data(Self.body(of: request).utf8) }
        Self.lock.lock()
        Self._requests.append(copy)
        Self.lock.unlock()
        if let failure = Self.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let (status, data) = Self.answer?(copy) ?? (404, Data()) // the copy: its body is already read from the stream
        if let target = Self.redirectTo, (300..<400).contains(status) {
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target.absoluteString])!
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            // Refused, the redirect's own answer is the answer (as URLSession gives it for a real one).
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        var fields = ["Content-Type": "application/json"]
        for (key, value) in Self.headers?(copy) ?? [:] { fields[key] = value }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
