import XCTest
import SwiftData
import AppIntents
import UserNotifications
import HITListCore
@testable import HITList
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Brief 200: small defensive mends before strangers install the app (the round-39 security review's items 3, 7, 8, 9
/// and 11). Nothing here leaves this process: the relay is a stub `URLProtocol`, the pasteboards are private ones made
/// for the test, and the stores are in memory.
@MainActor
final class StrangerHardeningTests: XCTestCase {

    // MARK: - 1. A locked phone does not read out or complete tasks (review 3)

    func testReadingAndCompletingTasksAskForAnUnlockedDeviceAndAddingDoesNot() {
        XCTAssertEqual(TodayTasksIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(CompleteTaskIntent.authenticationPolicy, .requiresAuthentication)
        // Adding stays hands-free: a locked phone in a pocket or a car still takes a task.
        XCTAssertEqual(AddTaskIntent.authenticationPolicy, .alwaysAllowed)
    }

    func testAReminderIsCompletedOnlyFromAnUnlockedDeviceAndSnoozedFromAny() throws {
        let actions = NotificationResponder.category.actions
        let complete = try XCTUnwrap(actions.first { $0.identifier == NotificationResponder.completeAction })
        let snooze = try XCTUnwrap(actions.first { $0.identifier == NotificationResponder.snoozeAction })
        XCTAssertTrue(complete.options.contains(.authenticationRequired))
        // Neither opens the app: iOS runs them in the background once the person has unlocked.
        XCTAssertFalse(complete.options.contains(.foreground))
        XCTAssertFalse(snooze.options.contains(.authenticationRequired))
    }

    // MARK: - 2. The app opens only the relay's own connect page (review 7)

    private static let link = InboxLink("https://relay.example.dev/#" + String(repeating: "k", count: 64))!

    func testOnlyTheRelaysOwnConnectPageIsOpened() {
        let link = Self.link
        let accepted = ["https://relay.example.dev/stream/connect?c=abc123",
                        "https://RELAY.example.dev/stream/connect?c=abc123",
                        "https://relay.example.dev:443/stream/connect?c=abc123"]
        for text in accepted {
            XCTAssertTrue(StreamInboxClient.isConnectPage(URL(string: text)!, of: link), text)
        }
        let refused = ["http://relay.example.dev/stream/connect?c=abc123",
                       "https://evil.example/stream/connect?c=abc123",
                       "https://relay.example.dev.evil.example/stream/connect?c=abc123",
                       "https://relay.example.dev/stream/connect/../../inbox/claim",
                       "https://relay.example.dev/stream/connectx?c=1",
                       "https://relay.example.dev/elsewhere",
                       "https://relay.example.dev:8443/stream/connect?c=abc123",
                       "https://user:pass@relay.example.dev/stream/connect?c=abc123",
                       "https://relay.example.dev/stream/connect#" + String(repeating: "k", count: 64),
                       "hitlist://task/00000000-0000-0000-0000-000000000000",
                       "javascript:alert(1)",
                       "file:///etc/hosts"]
        for text in refused {
            XCTAssertFalse(StreamInboxClient.isConnectPage(URL(string: text)!, of: link), text)
        }
        // A relay on this Mac for its own tests answers over plain http, as its link does.
        let local = InboxLink("http://127.0.0.1:8787/#" + String(repeating: "k", count: 64))!
        XCTAssertTrue(StreamInboxClient.isConnectPage(URL(string: "http://127.0.0.1:8787/stream/connect?c=1")!, of: local))
        XCTAssertFalse(StreamInboxClient.isConnectPage(URL(string: "http://127.0.0.1:9999/stream/connect?c=1")!, of: local))
    }

    func testAConnectLinkToAnotherAddressIsNeverHandedOn() async throws {
        HardeningRelayStub.reset()
        HardeningRelayStub.answer = { _ in (200, Data(#"{"url":"https://evil.example/stream/connect?c=abc"}"#.utf8)) }
        let client = StreamInboxClient.live(protocolClasses: [HardeningRelayStub.self])
        do {
            let reply = try await client.connectLink(link: Self.link)
            XCTFail("handed on \(reply.url)")
        } catch {
            XCTAssertEqual(StreamInboxProblem(error), .unreadable)
        }
        HardeningRelayStub.answer = { _ in (200, Data(#"{"url":"https://relay.example.dev/stream/connect?c=abc"}"#.utf8)) }
        let reply = try await client.connectLink(link: Self.link)
        XCTAssertEqual(reply.url.absoluteString, "https://relay.example.dev/stream/connect?c=abc")
    }

    // MARK: - 3. The relay's key never follows a redirect (review 8)

    func testTheInboxKeyNeverFollowsARedirect() async throws {
        HardeningRelayStub.reset()
        HardeningRelayStub.redirectTo = URL(string: "https://elsewhere.example/inbox/status")
        HardeningRelayStub.answer = { request in
            request.url?.host == "elsewhere.example" ? (200, Data(#"{"pending":0}"#.utf8)) : (302, Data())
        }
        let client = StreamInboxClient.live(protocolClasses: [HardeningRelayStub.self])
        do {
            _ = try await client.status(link: Self.link)
            XCTFail("the redirect was followed")
        } catch {
            XCTAssertEqual(StreamInboxProblem(error), .relayTrouble(302))
        }
        let hosts = HardeningRelayStub.requests.compactMap { $0.url?.host }
        XCTAssertEqual(hosts, ["relay.example.dev"])
    }

    // MARK: - 4. Sizes are clamped where text comes in from outside (review 9)

    private func claude(_ context: ModelContext) -> ClaudeToolHandler {
        ClaudeToolHandler(context: context, rule: ClaudeAccessRule(mode: .allExceptHidden), weekStart: 2)
    }

    func testClaudesDescriptionsAreCutToTheLimit() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let long = String(repeating: "d", count: TaskLimits.notesCharacters + 50)
        let added = claude(context).call(ClaudeTools.addTask, ["text": "Read the paste", "description": .string(long)])
        XCTAssertFalse(added.isError, added.text)
        let task = try XCTUnwrap(try context.fetch(FetchDescriptor<TaskItem>()).first { $0.title == "Read the paste" })
        XCTAssertEqual(task.notes.count, TaskLimits.notesCharacters)

        task.notes = "short"
        try context.save()
        let updated = claude(context).call(ClaudeTools.updateTask, ["id": .string(task.id.uuidString), "description": .string(long + "e")])
        XCTAssertFalse(updated.isError, updated.text)
        XCTAssertEqual(task.notes.count, TaskLimits.notesCharacters)
    }

    private static let past = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09
    private static let farFuture = Date(timeIntervalSince1970: 4_000_000_000) // 2096

    private func record(_ id: UUID, title: String, updatedAt: Date) -> Snapshot.TaskRecord {
        Snapshot.TaskRecord(id: id, title: title, notes: "", priority: 4, dueDate: nil, hasDueTime: false, isCompleted: false,
                            completedAt: nil, recurrence: nil, sortOrder: 0, projectID: nil, labelIDs: [],
                            createdAt: Self.past, updatedAt: updatedAt)
    }

    func testARestoredTitleIsCutToTheLimit() throws {
        let container = ModelContainerFactory.preview()
        let id = UUID()
        let snapshot = Snapshot(deviceName: "test", projects: [], labels: [],
                                tasks: [record(id, title: String(repeating: "t", count: TaskLimits.titleCharacters + 40), updatedAt: Self.past)],
                                filters: [])
        try SnapshotBuilder.restore(snapshot, into: container.mainContext)
        let task = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertEqual(task.title.count, TaskLimits.titleCharacters)
    }

    /// A backup dated in the future would win every later comparison, so a change made on this device after the
    /// restore would lose to it the next time the same file is restored.
    func testARestoredRecordIsNeverDatedLaterThanNow() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let now = Date()
        let taskID = UUID(), projectID = UUID(), labelID = UUID(), filterID = UUID(), boardID = UUID()
        // Written in the past, its records dated far in the future: they are dated when it was written.
        let snapshot = Snapshot(
            exportedAt: Self.past, deviceName: "test",
            projects: [.init(id: projectID, name: "Work", colorHex: "#888888", sortOrder: 0, createdAt: Self.past, updatedAt: Self.farFuture)],
            labels: [.init(id: labelID, name: "errand", colorHex: "#888888", createdAt: Self.past, updatedAt: Self.farFuture)],
            tasks: [record(taskID, title: "From the future", updatedAt: Self.farFuture)],
            filters: [.init(id: filterID, name: "Soon", query: "7 days", colorHex: "#888888", sortOrder: 0, createdAt: Self.past, updatedAt: Self.farFuture)],
            switchboards: [.init(id: boardID, name: "Board", sortOrder: 0, cadence: "daily", resetMinutes: 0, resetWeekday: 2,
                                 overdueBecomesTask: false, createdAt: Self.past, updatedAt: Self.farFuture)])
        try SnapshotBuilder.restore(snapshot, into: context, now: now)
        let task = try XCTUnwrap(try context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertLessThanOrEqual(task.updatedAt, now)
        XCTAssertLessThanOrEqual(try XCTUnwrap(try context.fetch(FetchDescriptor<Project>()).first).updatedAt, now)
        XCTAssertLessThanOrEqual(try XCTUnwrap(try context.fetch(FetchDescriptor<TaskLabel>()).first).updatedAt, now)
        XCTAssertLessThanOrEqual(try XCTUnwrap(try context.fetch(FetchDescriptor<SavedFilter>()).first).updatedAt, now)
        XCTAssertLessThanOrEqual(try XCTUnwrap(try context.fetch(FetchDescriptor<Switchboard>()).first).updatedAt, now)

        XCTAssertEqual(task.updatedAt, Self.past)

        // A change made here afterwards is kept when the same file is restored again.
        task.title = "Changed here"
        task.updatedAt = now.addingTimeInterval(1)
        try context.save()
        try SnapshotBuilder.restore(snapshot, into: context, now: now.addingTimeInterval(2))
        XCTAssertEqual(task.title, "Changed here")
    }

    /// A file that says it was written in the future too: its records are dated no later than the restore.
    func testAFileDatedInTheFutureIsDatedNow() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let now = Date()
        let snapshot = Snapshot(exportedAt: Self.farFuture, deviceName: "test", projects: [], labels: [],
                                tasks: [record(UUID(), title: "Forged", updatedAt: Self.farFuture)], filters: [])
        try SnapshotBuilder.restore(snapshot, into: context, now: now)
        XCTAssertEqual(try XCTUnwrap(try context.fetch(FetchDescriptor<TaskItem>()).first).updatedAt, now)
    }

    // MARK: - 6. What is copied for Claude does not travel (review 11), and the inbox link leaves the pasteboard (review 4)

    #if os(iOS)
    func testWhatIsCopiedForClaudeStaysOnThisPhoneAndExpires() throws {
        let now = Date()
        let options = Diagnostics.privateCopyOptions(now: now)
        XCTAssertEqual(options[.localOnly] as? Bool, true)
        XCTAssertEqual(options[.expirationDate] as? Date, now.addingTimeInterval(Diagnostics.privateCopyLifetime))

        let board = try XCTUnwrap(UIPasteboard.withUniqueName())
        defer { UIPasteboard.remove(withName: board.name) }
        Diagnostics.copyPrivately("{\"tasks\":[]}", to: board, now: now)
        XCTAssertEqual(board.string, "{\"tasks\":[]}")
    }
    #else
    func testWhatIsCopiedForClaudeIsConcealedAndStaysOnThisMac() throws {
        let board = NSPasteboard(name: NSPasteboard.Name("HITListTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        Diagnostics.copyPrivately("{\"tasks\":[]}", to: board)
        XCTAssertEqual(board.string(forType: .string), "{\"tasks\":[]}")
        XCTAssertTrue(board.types?.contains(Diagnostics.concealedType) ?? false)
    }
    #endif

    func testThePastedInboxLinkIsClearedOnlyWhileThePasteboardStillHoldsIt() {
        let text = Self.link.text
        let pasted = PastedText(text: text, changeCount: 7)
        // Still what was pasted, and it is the link that connected: cleared.
        XCTAssertTrue(pasted.shouldClear(after: Self.link, changeCount: 7))
        // Something else was copied since: left alone.
        XCTAssertFalse(pasted.shouldClear(after: Self.link, changeCount: 8))
        // What was pasted was not this link (the person typed another over it): left alone.
        let other = InboxLink("https://other.example.dev/#" + String(repeating: "q", count: 64))!
        XCTAssertFalse(pasted.shouldClear(after: other, changeCount: 7))
        // Something pasted that is no link at all: left alone.
        XCTAssertFalse(PastedText(text: "buy milk", changeCount: 7).shouldClear(after: Self.link, changeCount: 7))
    }

    func testClearingThePasteboardRemovesWhatItHolds() throws {
        #if os(iOS)
        let board = try XCTUnwrap(UIPasteboard.withUniqueName())
        defer { UIPasteboard.remove(withName: board.name) }
        board.string = Self.link.text
        let pasted = PastedText(text: Self.link.text, changeCount: board.changeCount)
        XCTAssertTrue(pasted.clearIfStillHeld(after: Self.link, in: board))
        XCTAssertNil(board.string)
        #else
        let board = NSPasteboard(name: NSPasteboard.Name("HITListTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString(Self.link.text, forType: .string)
        let pasted = PastedText(text: Self.link.text, changeCount: board.changeCount)
        XCTAssertTrue(pasted.clearIfStillHeld(after: Self.link, in: board))
        XCTAssertNil(board.string(forType: .string))
        #endif
    }
}

/// Stands in for the relay (and any other address): records each request, answers as told, and can answer with a
/// redirect. Nothing leaves this process.
final class HardeningRelayStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _requests: [URLRequest] = []
    nonisolated(unsafe) private static var _answer: (@Sendable (URLRequest) -> (Int, Data))?
    nonisolated(unsafe) private static var _redirect: URL?

    static var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    static var answer: (@Sendable (URLRequest) -> (Int, Data))? {
        get { lock.lock(); defer { lock.unlock() }; return _answer }
        set { lock.lock(); _answer = newValue; lock.unlock() }
    }
    static var redirectTo: URL? {
        get { lock.lock(); defer { lock.unlock() }; return _redirect }
        set { lock.lock(); _redirect = newValue; lock.unlock() }
    }

    static func reset() {
        lock.lock()
        _requests = []
        _answer = nil
        _redirect = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._requests.append(request)
        Self.lock.unlock()
        let (status, data) = Self.answer?(request) ?? (404, Data())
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
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
