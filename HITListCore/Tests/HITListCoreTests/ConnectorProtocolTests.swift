import XCTest
@testable import HITListCore

/// Round 42, brief 223: what HITList and the relay say to each other for the Claude account's connector.
final class ConnectorProtocolTests: XCTestCase {
    private let link = InboxLink("https://relay.example.workers.dev/#0123456789abcdef0123456789abcdef")!
    private let asked = Date(timeIntervalSince1970: 1_798_400_000)

    private func call(_ id: String, _ tool: String = "add_tasks") -> ConnectorCall { ConnectorCall(id: id, tool: tool, askedAt: asked) }
    private func fields(_ reply: ConnectorReply) throws -> [String: JSONValue] {
        try XCTUnwrap(JSONValue.decode(Data(reply.text.utf8)).objectValue)
    }

    // MARK: Requests

    func testTheKeyIsInAHeaderAndNeverInAnAddress() {
        for endpoint in ConnectorAPI.Endpoint.allCases {
            let request = ConnectorAPI.request(endpoint, link: link)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(link.key)")
            XCTAssertFalse(request.url!.absoluteString.contains(link.key))
            XCTAssertEqual(request.httpMethod, [.code, .disconnect].contains(endpoint) ? "POST" : "GET")
        }
        let socket = ConnectorAPI.socket(device: "Mac-1A2B3C4D", platform: "macOS", link: link)
        XCTAssertEqual(socket.url?.absoluteString, "wss://relay.example.workers.dev/connector/socket?device=Mac-1A2B3C4D&platform=macOS")
        XCTAssertEqual(socket.value(forHTTPHeaderField: "Authorization"), "Bearer \(link.key)")
        // Only a relay on this Mac, for its tests, is spoken to in the clear.
        let local = InboxLink("http://127.0.0.1:8820/#0123456789abcdef0123456789abcdef")!
        XCTAssertEqual(ConnectorAPI.socket(device: "Mac 1&2", platform: "macOS", link: local).url?.absoluteString,
                       "ws://127.0.0.1:8820/connector/socket?device=Mac%201%262&platform=macOS")
    }

    func testTheStatusIsRead() throws {
        let json = """
            {"address":"https://relay.example.workers.dev/mcp","apps":[{"name":"Claude","since":"2026-12-27T18:00:00.000Z","lastUsedAt":null}],
             "devices":[{"device":"Mac-1","platform":"macOS","connected":true,"lastSeenAt":"2026-12-27T18:05:00Z","sees":"All tasks but @private"},
                        {"device":"iPhone-2","platform":"iOS","connected":false,"lastSeenAt":null,"sees":"Only tasks with @claude"},
                        {"device":"iPad-3","platform":"iPadOS","connected":false}],
             "copy":{"asOf":"2026-12-27T18:04:00Z","characters":5120},"waiting":2,"later":"unknown"}
            """
        let status = try InboxAPI.decode(ConnectorStatus.self, from: Data(json.utf8))
        XCTAssertTrue(status.isAddress(of: link))
        XCTAssertEqual(status.apps.map(\.name), ["Claude"])
        XCTAssertNil(status.apps[0].lastUsedAt)
        XCTAssertEqual(status.copy?.characters, 5120)
        XCTAssertEqual(status.waiting, 2)
        XCTAssertEqual(status.differing(from: "All tasks but @private", on: "Mac-1").map(\.device), ["iPhone-2"], "one that says nothing is not blamed")
        let bare = try InboxAPI.decode(ConnectorStatus.self, from: Data(#"{"address":"https://elsewhere.example/mcp"}"#.utf8))
        XCTAssertEqual(bare, ConnectorStatus(address: URL(string: "https://elsewhere.example/mcp")!))
        XCTAssertFalse(bare.isAddress(of: link), "another address is not offered")
    }

    func testTheCodeIsRead() throws {
        let code = try InboxAPI.decode(ConnectorCode.self, from: Data(#"{"code":"K7MP-2QXW","expiresAt":"2026-12-27T18:10:00.000Z"}"#.utf8))
        XCTAssertEqual(code.code, "K7MP-2QXW")
    }

    // MARK: Messages

    func testTheRelaysMessagesAreRead() {
        XCTAssertEqual(ConnectorMessage(#"{"type":"welcome","want":["definitions"]}"#), .welcome(wantsDefinitions: true))
        XCTAssertEqual(ConnectorMessage(#"{"type":"welcome"}"#), .welcome(wantsDefinitions: false))
        XCTAssertEqual(ConnectorMessage(#"{"type":"offer","id":"a","tool":"find_tasks","arguments":{"filter":"today","limit":5},"askedAt":"2026-12-27T14:13:20.000Z","readOnly":true}"#),
                       .offer(ConnectorCall(id: "a", tool: "find_tasks", arguments: ["filter": "today", "limit": 5],
                                            askedAt: Date(timeIntervalSince1970: 1_798_380_800), readOnly: true)))
        XCTAssertEqual(ConnectorMessage(#"{"type":"go","id":"a"}"#), .go(id: "a"))
        XCTAssertEqual(ConnectorMessage(#"{"type":"gone","id":"a"}"#), .gone(id: "a"))
        XCTAssertEqual(ConnectorMessage("pong"), .pong)
        for junk in ["", "{}", "[]", "ping", #"{"type":"go"}"#, #"{"type":"go","id":""}"#, #"{"type":"offer","id":"a","tool":"x"}"#,
                     #"{"type":"offer","id":"a","askedAt":"2026-12-27T14:13:20Z"}"#, #"{"type":"dance","id":"a"}"#, "not json"] {
            XCTAssertEqual(ConnectorMessage(junk), .unknown, junk)
        }
    }

    func testWhatIsSent() throws {
        XCTAssertEqual(try fields(.hello(app: "1.0.1 (39)", definitions: "ab", sees: "All tasks but @private")),
                       ["type": "hello", "protocol": 1, "app": "1.0.1 (39)", "definitions": "ab", "sees": "All tasks but @private"])
        XCTAssertEqual(try fields(.take(id: "a")), ["type": "take", "id": "a"])
        XCTAssertEqual(try fields(.result(id: "a", text: "{\"é\":\"line\\nbreak\"}", isError: false)),
                       ["type": "result", "id": "a", "text": "{\"é\":\"line\\nbreak\"}", "isError": false])
        XCTAssertEqual(try fields(.copy(asOf: asked, text: "…")), ["type": "copy", "asOf": .string(asked.formatted(.iso8601)), "text": "…"])
        XCTAssertEqual(try fields(.copy(asOf: asked, text: nil))["text"], .null)
        XCTAssertEqual(try fields(.bye), ["type": "bye"])
        let definitions = try fields(.definitions(.current))
        XCTAssertEqual(definitions["tools"]?.arrayValue?.count, ClaudeTools.all.count)
        XCTAssertEqual(definitions["hash"], .string(ConnectorDefinitions.current.hash))
    }

    func testTheToolsNameChangesOnlyWithThem() {
        let tool = MCPTool(name: "a", title: "A", description: "Does a.", inputSchema: ["type": "object", "properties": ["x": ["type": "string"], "y": ["type": "string"]]], readOnly: true)
        var other = tool
        other.description = "Does b."
        let one = ConnectorDefinitions(instructions: "i", tools: [tool])
        XCTAssertEqual(one.hash, ConnectorDefinitions(instructions: "i", tools: [tool]).hash)
        XCTAssertNotEqual(one.hash, ConnectorDefinitions(instructions: "i", tools: [other]).hash)
        XCTAssertNotEqual(one.hash, ConnectorDefinitions(instructions: "j", tools: [tool]).hash)
    }

    // MARK: A call is done after "go", once

    func testACallIsDoneOnlyAfterGo() {
        var session = ConnectorSession()
        XCTAssertEqual(session.hear(.offer(call("a"))), [.send(.take(id: "a"))])
        XCTAssertTrue(session.waitsForWord)
        XCTAssertEqual(session.hear(.go(id: "a")), [.run(call("a"))])
        XCTAssertFalse(session.waitsForWord)
    }

    func testACallThatIsGoneIsNotDone() {
        var session = ConnectorSession()
        _ = session.hear(.offer(call("a")))
        XCTAssertEqual(session.hear(.gone(id: "a")), [])
        XCTAssertEqual(session.hear(.go(id: "a")), [], "a word that comes after it is no word")
    }

    func testGoWithoutAnOfferDoesNothing() {
        var session = ConnectorSession()
        XCTAssertEqual(session.hear(.go(id: "a")), [])
    }

    func testNothingIsDoneTwice() {
        var session = ConnectorSession()
        _ = session.hear(.offer(call("a")))
        _ = session.hear(.go(id: "a"))
        XCTAssertEqual(session.hear(.go(id: "a")), [])
        XCTAssertEqual(session.hear(.offer(call("a"))), [], "nor taken again")
        session.reopened()
        XCTAssertEqual(session.hear(.offer(call("a"))), [], "nor over another socket")
        XCTAssertEqual(session.hear(.go(id: "a")), [])
    }

    func testAnOfferDiesWithItsSocket() {
        var session = ConnectorSession()
        _ = session.hear(.offer(call("a")))
        session.reopened()
        XCTAssertEqual(session.hear(.go(id: "a")), [])
        XCTAssertEqual(session.hear(.offer(call("a"))), [.send(.take(id: "a"))], "offered again it can be taken")
        XCTAssertEqual(session.hear(.go(id: "a")), [.run(call("a"))])
    }

    /// An iPhone suspended between `take` and `go` hears the `go` when it is opened next. By then Claude has been told that nobody knows,
    /// and has perhaps asked anew: done now, the task would be there twice.
    func testAGoHeardLongAfterIsNotDone() {
        var session = ConnectorSession()
        _ = session.hear(.offer(call("a")), now: asked)
        let reply = ConnectorReply.result(id: "a", text: ConnectorSession.tooLate, isError: true)
        XCTAssertEqual(session.hear(.go(id: "a"), now: asked.addingTimeInterval(400)), [.send(reply)])
        XCTAssertEqual(session.hear(.go(id: "a"), now: asked.addingTimeInterval(401)), [], "nor later")
        XCTAssertFalse(session.waitsForWord)
        session.reopened()
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false), now: asked.addingTimeInterval(402)), [.send(reply), .welcomed])
        _ = session.hear(.offer(call("b")), now: asked)
        XCTAssertEqual(session.hear(.go(id: "b"), now: asked.addingTimeInterval(20)), [.run(call("b"))], "a slow line is no sleep")
    }

    /// The answer to a change is said again over the next socket: the last one may have broken with it on the way.
    func testAChangesAnswerIsSaidAgainOverTheNextSocket() {
        var session = ConnectorSession()
        var question = call("q")
        question.readOnly = true
        let reply = ConnectorReply.result(id: "a", text: "{}", isError: false)
        session.answered(question, with: .result(id: "q", text: "{}", isError: false), now: asked)
        session.answered(call("a"), with: reply, now: asked)
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false), now: asked), [.welcomed], "not over the socket it was said on")
        session.reopened()
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false), now: asked.addingTimeInterval(599)), [.send(reply), .welcomed])
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false), now: asked.addingTimeInterval(599)), [.welcomed], "once a socket")
        session.reopened()
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false), now: asked.addingTimeInterval(601)), [.welcomed], "nor for ever")
        for n in 0..<50 { session.answered(call("\(n)"), with: .result(id: "\(n)", text: "{}", isError: false), now: asked) }
        session.reopened()
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false), now: asked).count, ConnectorSession.saidAgainAtMost + 1)
    }

    func testTheRelayIsToldTheToolsWhenItAsks() {
        var session = ConnectorSession()
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: true)), [.send(.definitions(.current)), .welcomed])
        XCTAssertEqual(session.hear(.welcome(wantsDefinitions: false)), [.welcomed])
        XCTAssertEqual(session.hear(.unknown), [])
    }

    func testAChangeThatWaitedIsReadAsOfWhenItWasAsked() {
        let day: TimeInterval = 86_400
        XCTAssertEqual(call("a").moment(now: asked.addingTimeInterval(2)), asked)
        XCTAssertEqual(call("a").moment(now: asked.addingTimeInterval(3 * day)), asked)
        let late = asked.addingTimeInterval(30 * day)
        XCTAssertEqual(call("a").moment(now: late), late, "no relay keeps one that long")
        let early = asked.addingTimeInterval(-5)
        XCTAssertEqual(call("a").moment(now: early), early, "a clock ahead of this one asks nothing of tomorrow")
    }
}
