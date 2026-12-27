import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Round 42, brief 223: this device's socket to the relay for the connector of the Claude account. The relay, the time and the
/// tasks are pretend ones: nothing here waits by the clock, and nothing leaves the process.
@MainActor
final class ClaudeAccountConnectorTests: XCTestCase {
    /// Time that passes when a test says so. On the main actor like all else here: a type inside a class of the main actor is
    /// not on it by itself, and two threads in `sleepers` ended a run of the tests now and then.
    @MainActor
    final class ManualTime {
        private(set) var now = Date(timeIntervalSince1970: 1_798_400_000)
        private var sleepers: [(id: Int, until: Date, wake: CheckedContinuation<Void, Never>)] = []
        private var next = 0

        func sleep(_ duration: Duration) async {
            guard !Task.isCancelled else { return }
            next += 1
            let id = next, until = now.addingTimeInterval(TimeInterval(duration.components.seconds) + TimeInterval(duration.components.attoseconds) / 1e18)
            await withTaskCancellationHandler {
                await withCheckedContinuation { sleepers.append((id, until, $0)) }
            } onCancel: {
                Task { @MainActor in self.wake { $0.id == id } }
            }
        }

        private func wake(_ which: ((id: Int, until: Date, wake: CheckedContinuation<Void, Never>)) -> Bool) {
            let due = sleepers.filter(which)
            sleepers.removeAll(where: which)
            due.forEach { $0.wake.resume() }
        }

        /// In steps, so that what wakes early and sleeps again wakes again in time.
        func pass(_ seconds: TimeInterval, step: TimeInterval = 0.5) async {
            let end = now.addingTimeInterval(seconds)
            while now < end {
                now = min(end, now.addingTimeInterval(step))
                wake { $0.until <= self.now }
                await settle()
            }
        }
    }

    /// The relay's end of one socket.
    @MainActor
    final class PretendSocket: ConnectorSocket {
        let request: URLRequest
        private(set) var sent: [String] = []
        private(set) var isOpen = false
        private(set) var isClosed = false
        var refuses: StreamInboxProblem?
        var answersPings = true
        private var waiting: [String] = []
        private var receiver: CheckedContinuation<String, Error>?

        init(_ request: URLRequest) { self.request = request }
        func open() { isOpen = true }
        func send(_ text: String) async throws {
            if isClosed { throw StreamInboxProblem.unreachable }
            sent.append(text)
            if text == ConnectorAPI.ping, answersPings { Task { await say(ConnectorAPI.pong) } }
        }
        func receive() async throws -> String {
            if let refuses { throw refuses }
            if isClosed { throw StreamInboxProblem.unreachable }
            if !waiting.isEmpty { return waiting.removeFirst() }
            return try await withCheckedThrowingContinuation { receiver = $0 }
        }
        func close() {
            isClosed = true
            receiver?.resume(throwing: StreamInboxProblem.unreachable)
            receiver = nil
        }
        /// The relay ends it, and says why.
        func end(_ problem: StreamInboxProblem) async {
            isClosed = true
            receiver?.resume(throwing: problem)
            receiver = nil
            await ClaudeAccountConnectorTests.settle()
        }
        /// The relay says something.
        func say(_ text: String) async {
            if let receiver {
                self.receiver = nil
                receiver.resume(returning: text)
            } else {
                waiting.append(text)
            }
            await ClaudeAccountConnectorTests.settle()
        }
        func offer(_ id: String, _ tool: String = "add_tasks", readOnly: Bool = false) async {
            await say(#"{"type":"offer","id":"\#(id)","tool":"\#(tool)","arguments":{},"askedAt":"2026-12-27T14:13:20Z","readOnly":\#(readOnly)}"#)
        }
        func go(_ id: String) async { await say(#"{"type":"go","id":"\#(id)"}"#) }
        func welcome(want: Bool = false) async { await say(want ? #"{"type":"welcome","want":["definitions"]}"# : #"{"type":"welcome"}"#) }

        /// The types of what was sent, "ping" among them.
        var kinds: [String] { sent.map { field($0, "type") ?? $0 } }
        func field(_ text: String, _ name: String) -> String? { (try? JSONValue.decode(Data(text.utf8)))?[name]?.stringValue }
        func last(_ type: String) -> [String: JSONValue]? {
            sent.last { field($0, "type") == type }.flatMap { try? JSONValue.decode(Data($0.utf8)).objectValue }
        }
    }

    static func settle() async { for _ in 0..<60 { await Task.yield() } }
    private func settle() async { await Self.settle() }

    private var defaults: UserDefaults!
    private var suite = ""
    private var time: ManualTime!
    private var sockets: [PretendSocket] = []
    private var done: [String] = []
    private var copy: String?
    private var iCloud = 0
    private var hasRelay = true
    private var refuses: StreamInboxProblem?
    private var answers: (ConnectorCall) -> MCPToolResult = { _ in MCPToolResult(text: "{}") }
    private var onCall: () -> Void = {}
    private let link = InboxLink("https://relay.example.workers.dev/#0123456789abcdef0123456789abcdef")!

    override func setUp() async throws {
        suite = "account-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        time = ManualTime()
        sockets = []; done = []; copy = nil; iCloud = 0; hasRelay = true; refuses = nil; onCall = {}
        PretendConnectorRelay.status = nil
        answers = { _ in MCPToolResult(text: "{}") }
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func connector(on: Bool = true, stands: Bool = true) -> ClaudeAccountConnector {
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = on
        settings.isAccountOn = on
        let time = time!
        return ClaudeAccountConnector(
            settings: settings, relay: { [unowned self] in hasRelay ? .init(link: link, device: "Mac-1A2B3C4D") : nil },
            client: .live(protocolClasses: [PretendConnectorRelay.self]),
            makeSocket: { [unowned self] request in
                let socket = PretendSocket(request)
                socket.refuses = refuses
                sockets.append(socket)
                return socket
            },
            perform: { [unowned self] call in
                done.append(call.id)
                onCall()
                return answers(call)
            },
            copyText: { [unowned self] in copy }, reachICloud: { [unowned self] in iCloud += 1 }, standsInTheBackground: stands,
            clock: { time.now }, sleep: { await time.sleep($0) }, log: { _, _ in })
    }

    /// Switched on, open and welcome.
    private func ready(stands: Bool = true) async -> (ClaudeAccountConnector, PretendSocket) {
        let connector = connector(stands: stands)
        if !stands { connector.sceneChanged(inFront: true) }
        connector.refresh()
        await settle()
        let socket = sockets[0]
        await socket.welcome()
        return (connector, socket)
    }

    // MARK: Off, and no relay

    func testOffNothingIsOpened() async {
        let connector = connector(on: false)
        connector.refresh()
        connector.hurry()
        await connector.handleWakePush()
        await settle()
        XCTAssertTrue(sockets.isEmpty)
        XCTAssertEqual(connector.state, .off)
        // The account's switch alone opens nothing either: Claude integration is the first of the two.
        connector.settings.isAccountOn = true
        connector.refresh()
        await settle()
        XCTAssertTrue(sockets.isEmpty)
    }

    func testWithNoRelayItSaysSo() async {
        hasRelay = false
        let connector = connector()
        connector.refresh()
        await settle()
        XCTAssertEqual(connector.state, .noRelay)
        // The Stream ring's page connects one: this follows.
        hasRelay = true
        connector.refresh()
        await settle()
        XCTAssertEqual(sockets.count, 1)
    }

    // MARK: A socket and a call

    func testItSaysWhoItIsAndGivesTheToolsWhenAsked() async throws {
        let connector = connector()
        connector.settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        connector.refresh()
        XCTAssertEqual(connector.state, .connecting)
        await settle()
        let socket = try XCTUnwrap(sockets.first)
        XCTAssertTrue(socket.isOpen)
        XCTAssertEqual(socket.request.value(forHTTPHeaderField: "Authorization"), "Bearer \(link.key)")
        let hello = try XCTUnwrap(socket.last("hello"))
        XCTAssertEqual(hello["protocol"], 1)
        XCTAssertEqual(hello["definitions"], .string(ConnectorDefinitions.current.hash))
        XCTAssertEqual(hello["sees"], "All tasks but @private")
        XCTAssertEqual(connector.state, .connecting, "not ready until the relay says so")
        await socket.welcome(want: true)
        XCTAssertEqual(connector.state, .ready)
        XCTAssertEqual(socket.last("definitions")?["tools"]?.arrayValue?.count, ClaudeTools.all.count)
    }

    func testACallIsDoneAfterGoAndAnswered() async throws {
        let (_, socket) = await ready()
        answers = { call in MCPToolResult(text: "{\"moment\":\(Int(call.askedAt.timeIntervalSince1970))}") }
        await socket.offer("a")
        XCTAssertEqual(socket.last("take")?["id"], "a")
        XCTAssertEqual(done, [], "nothing before the relay says go")
        await socket.go("a")
        XCTAssertEqual(done, ["a"])
        XCTAssertEqual(socket.last("result"), ["type": "result", "id": "a", "isError": false, "text": "{\"moment\":1798380800}"])
        await socket.go("a")
        await socket.offer("a")
        await socket.go("a")
        XCTAssertEqual(done, ["a"], "once, whatever is said after")
    }

    func testACallThatIsGoneIsNotDone() async {
        let (_, socket) = await ready()
        await socket.offer("a")
        await socket.say(#"{"type":"gone","id":"a"}"#)
        await socket.go("a")
        XCTAssertEqual(done, [])
    }

    func testAnAnswerTooLongIsSaidInstead() async throws {
        let (_, socket) = await ready()
        answers = { _ in MCPToolResult(text: String(repeating: "x", count: ConnectorAPI.maxAnswer + 1)) }
        await socket.offer("a", readOnly: true)
        await socket.go("a")
        XCTAssertEqual(socket.last("result")?["text"], .string(ClaudeAccountWords.tooLong))
        XCTAssertEqual(socket.last("result")?["isError"], true)
    }

    /// The switch goes off between Claude's question and the relay's word: nothing is read or changed, and Claude hears why.
    func testSwitchedOffInTheMiddleNothingIsDone() async {
        let (connector, socket) = await ready()
        await socket.offer("a")
        connector.settings.isAllowed = false
        await socket.go("a")
        XCTAssertEqual(done, [])
        XCTAssertEqual(socket.last("result")?["text"], .string(ClaudeWire.accessOffMessage))
        XCTAssertEqual(socket.last("result")?["isError"], true)
    }

    func testSwitchingOffTakesTheCopyAwayAndCloses() async {
        let (connector, socket) = await ready()
        connector.setOn(false)
        XCTAssertEqual(connector.state, .off)
        await settle()
        XCTAssertEqual(socket.kinds.suffix(2), ["copy", "bye"])
        XCTAssertEqual(socket.last("copy")?["text"], .null)
        XCTAssertTrue(socket.isClosed)
        await time.pass(600)
        XCTAssertEqual(sockets.count, 1, "and nothing is opened again")
        connector.settings.isAccountOn = true
        connector.refresh()
        await settle()
        XCTAssertEqual(sockets.count, 2, "until it is on again")
    }

    func testOffAndOnAgainAtOnceIsOn() async {
        let (connector, socket) = await ready()
        connector.settings.isAccountOn = false
        connector.refresh()
        connector.settings.isAccountOn = true
        connector.refresh()
        await time.pass(5)
        XCTAssertTrue(socket.isClosed)
        XCTAssertEqual(sockets.count, 2)
        await sockets[1].welcome()
        XCTAssertEqual(connector.state, .ready)
    }

    // MARK: A socket that dies

    func testADeadSocketIsReplacedAndItsOfferIsNot() async {
        let (connector, first) = await ready()
        await first.offer("a")
        first.close()
        await settle()
        XCTAssertEqual(connector.state, .connecting, "one that worked is opened again without a word")
        await time.pass(1.5)
        XCTAssertEqual(sockets.count, 2)
        await sockets[1].welcome()
        XCTAssertEqual(connector.state, .ready)
        await sockets[1].go("a")
        XCTAssertEqual(done, [], "an offer dies with its socket")
        await sockets[1].offer("a")
        await sockets[1].go("a")
        XCTAssertEqual(done, ["a"])
    }

    /// The line broke as a change was done: its answer is said again over the next socket, once, and the change is not done
    /// again. A question's is not: the relay asks somebody else.
    func testAnAnswerTheLineSwallowedIsSaidAgain() async throws {
        let (connector, first) = await ready()
        onCall = { first.close() }
        await first.offer("a")
        await first.go("a")
        XCTAssertEqual(done, ["a"])
        XCTAssertNil(first.last("result"))
        onCall = {}
        await time.pass(1.5)
        await sockets[1].welcome()
        XCTAssertEqual(sockets[1].last("result")?["id"], "a")
        XCTAssertEqual(done, ["a"])
        await sockets[1].offer("b", readOnly: true)
        await sockets[1].go("b")
        let said = sockets[1].kinds.filter { $0 == "result" }.count
        connector.ruleChanged()
        await sockets[1].welcome()
        XCTAssertEqual(sockets[1].kinds.filter { $0 == "result" }.count, said, "a second hello on one socket brings nothing up again")
        // Ten minutes later nobody waits for it any more.
        await time.pass(601, step: 5)
        sockets[1].close()
        await time.pass(1.5)
        await sockets.last?.welcome()
        XCTAssertNil(sockets.last?.last("result"))
    }

    /// Two copies of HITList on one Mac: the relay keeps the newer's socket, and the older does not take it back at once.
    func testAnotherHITListOnThisDeviceKeepsItsSocket() async {
        let (connector, socket) = await ready()
        await socket.end(.openTwice)
        XCTAssertEqual(connector.state, .trouble(.openTwice))
        await time.pass(120, step: 1)
        XCTAssertEqual(sockets.count, 1)
        // The person comes to this one.
        connector.hurry()
        await settle()
        XCTAssertEqual(sockets.count, 2)
    }

    func testTheRelaysReasonsForClosingAreRead() {
        XCTAssertEqual(RelaySocket.problem(closeCode: 4001), .openTwice)
        XCTAssertEqual(RelaySocket.problem(closeCode: 4002), .relayTooOld)
        XCTAssertEqual(RelaySocket.problem(closeCode: 4003), .keyRefused)
        for code in [0, 1000, 1001, 1005, 1006, 1011] { XCTAssertNil(RelaySocket.problem(closeCode: code)) }
    }

    /// A Mac about to sleep takes its name off the list; awake, it is on it again, over the same socket if that lived.
    func testAMacThatSleepsSaysSo() async {
        let (connector, socket) = await ready()
        connector.doze()
        await settle()
        XCTAssertEqual(socket.kinds.last, "bye")
        XCTAssertFalse(socket.isClosed)
        connector.hurry()
        await settle()
        XCTAssertEqual(socket.kinds.suffix(2), ["hello", "ping"])
        // Nothing said that it woke: its own next look does.
        connector.doze()
        await settle()
        let hellos = socket.kinds.filter { $0 == "hello" }.count
        await time.pass(45)
        XCTAssertEqual(socket.kinds.filter { $0 == "hello" }.count, hellos + 1)
        await time.pass(300)
        XCTAssertEqual(socket.kinds.filter { $0 == "hello" }.count, hellos + 1, "once")
    }

    func testARelayThatRefusesSaysWhyAndIsAskedEverMoreRarely() async {
        refuses = .keyRefused
        let connector = connector()
        connector.refresh()
        await settle()
        XCTAssertEqual(connector.state, .trouble(.keyRefused))
        await time.pass(1); XCTAssertEqual(sockets.count, 2)
        await time.pass(3); XCTAssertEqual(sockets.count, 3)
        await time.pass(10); XCTAssertEqual(sockets.count, 4)
        await time.pass(1_800, step: 5)
        XCTAssertLessThan(sockets.count, 14, "half an hour of trouble is a handful of tries")
        // The network's return, a Mac that woke or an app that came forward does not wait for the next.
        refuses = nil
        let before = sockets.count
        connector.hurry()
        await settle()
        XCTAssertEqual(sockets.count, before + 1)
        await sockets[before].welcome()
        XCTAssertEqual(connector.state, .ready)
    }

    func testARelayThatNeverSaysWelcomeIsGivenUp() async {
        let connector = connector()
        connector.refresh()
        await time.pass(13)
        XCTAssertTrue(sockets[0].isClosed)
        await time.pass(2)
        XCTAssertEqual(sockets.count, 2)
    }

    func testASilentSocketIsAskedWhetherItLives() async {
        let (connector, socket) = await ready()
        // Answered, it stays, for hours.
        await time.pass(2 * 3_600, step: 5)
        XCTAssertEqual(sockets.count, 1)
        let asked = socket.sent.filter { $0 == ConnectorAPI.ping }.count
        XCTAssertGreaterThan(asked, 100)
        XCTAssertLessThan(asked, 250, "about twice a minute")
        // Not answered any more, it is replaced.
        socket.answersPings = false
        for _ in 0..<120 where sockets.count == 1 { await time.pass(1) }
        XCTAssertTrue(socket.isClosed)
        XCTAssertEqual(sockets.count, 2)
        await sockets.last?.welcome()
        XCTAssertEqual(connector.state, .ready)
    }

    /// A Mac that woke from sleep finds out within seconds, not at the next silent minute.
    func testAMacThatWokeAsksAtOnce() async {
        let (connector, socket) = await ready()
        socket.answersPings = false
        connector.hurry()
        await settle()
        XCTAssertEqual(socket.sent.last, ConnectorAPI.ping)
        await time.pass(13)
        XCTAssertTrue(socket.isClosed)
    }

    // MARK: The iPhone

    func testAnIPhoneHasASocketOnlyInFront() async {
        let connector = connector(stands: false)
        connector.refresh()
        await settle()
        XCTAssertTrue(sockets.isEmpty)
        XCTAssertEqual(connector.state, .asleep)
        connector.sceneChanged(inFront: true)
        await settle()
        XCTAssertEqual(sockets.count, 1)
        await sockets[0].welcome()
        connector.sceneChanged(inFront: false)
        await settle()
        XCTAssertEqual(sockets[0].kinds.last, "bye", "the relay offers it nothing more")
        XCTAssertTrue(sockets[0].isClosed)
        XCTAssertEqual(connector.state, .asleep)
        await time.pass(600)
        XCTAssertEqual(sockets.count, 1)
    }

    private func woken(_ connector: ClaudeAccountConnector) -> Task<Void, Never> { Task { await connector.handleWakePush() } }

    func testWokenItAnswersWaitsALittleAndLeaves() async {
        let connector = connector(stands: false)
        let push = woken(connector)
        await settle()
        let socket = sockets[0]
        await socket.welcome()
        await socket.offer("a")
        await socket.go("a")
        XCTAssertEqual(done, ["a"])
        // The next question comes while it lingers, and is answered over the same socket.
        await time.pass(5)
        await socket.offer("b", readOnly: true)
        await socket.go("b")
        XCTAssertEqual(done, ["a", "b"])
        XCTAssertFalse(socket.isClosed)
        XCTAssertEqual(iCloud, 0)
        await time.pass(ClaudeAccountConnector.lingers + 1)
        await push.value
        XCTAssertEqual(socket.kinds.last, "bye")
        XCTAssertTrue(socket.isClosed)
        XCTAssertEqual(iCloud, 1, "what was changed gets its moment with iCloud")
        XCTAssertEqual(sockets.count, 1)
    }

    func testAQuestionAloneAsksNothingOfICloud() async {
        let connector = connector(stands: false)
        let push = woken(connector)
        await settle()
        await sockets[0].welcome()
        await sockets[0].offer("a", readOnly: true)
        await sockets[0].go("a")
        await time.pass(ClaudeAccountConnector.lingers + 1)
        await push.value
        XCTAssertEqual(iCloud, 0)
    }

    /// iOS gives about thirty seconds: however many questions come, it leaves in time, with some left for iCloud.
    func testHoweverMuchIsAskedItLeavesInTime() async {
        let connector = connector(stands: false)
        let started = time.now
        let push = woken(connector)
        await settle()
        await sockets[0].welcome()
        for n in 0..<30 where !sockets[0].isClosed {
            await sockets[0].offer("\(n)")
            await sockets[0].go("\(n)")
            await time.pass(1)
        }
        await push.value
        XCTAssertLessThanOrEqual(time.now.timeIntervalSince(started), 20)
        XCTAssertEqual(iCloud, 1)
    }

    /// Opened by the person while it answers: the socket stays, and nothing says goodbye.
    func testOpenedWhileItAnswersItStays() async {
        let connector = connector(stands: false)
        let push = woken(connector)
        await settle()
        await sockets[0].welcome()
        connector.sceneChanged(inFront: true)
        await time.pass(30)
        await push.value
        XCTAssertFalse(sockets[0].kinds.contains("bye"))
        XCTAssertEqual(connector.state, .ready)
        XCTAssertEqual(sockets.count, 1)
    }

    func testAPushIsOursOnlyWithItsWord() {
        XCTAssertTrue(ClaudeAccountConnector.isWakePush(["hitlist": ["inbox": 1, "claude": 1]]))
        XCTAssertFalse(ClaudeAccountConnector.isWakePush(["hitlist": ["inbox": 1]]), "the ring's own")
        XCTAssertFalse(ClaudeAccountConnector.isWakePush(["ck": ["ce": 2]]))
        XCTAssertTrue(StreamInbox.isWakePush(["hitlist": ["inbox": 1, "claude": 1]]), "an older HITList takes it for the ring's")
    }

    // MARK: The copy

    func testTheCopyIsSentOnlyWhenAskedForAndWhenItChanged() async {
        copy = "one"
        let (connector, socket) = await ready()
        await time.pass(20)
        XCTAssertEqual(socket.last("copy")?["text"], .null, "none is kept: one left from before goes")
        connector.setKeepsCopy(true)
        await settle()
        XCTAssertEqual(socket.last("copy")?["text"], "one")
        let count = socket.kinds.filter { $0 == "copy" }.count
        connector.tasksChanged()
        await time.pass(20)
        XCTAssertEqual(socket.kinds.filter { $0 == "copy" }.count, count, "the same is not sent again")
        copy = "two"
        for _ in 0..<5 { connector.tasksChanged(); await time.pass(2) }
        XCTAssertEqual(socket.last("copy")?["text"], "one", "not in the middle of a run of changes")
        await time.pass(20)
        XCTAssertEqual(socket.last("copy")?["text"], "two")
        XCTAssertEqual(socket.kinds.filter { $0 == "copy" }.count, count + 1)
        connector.setKeepsCopy(false)
        await settle()
        XCTAssertEqual(socket.last("copy")?["text"], .null)
    }

    /// The choice of what Claude sees changes: the relay hears the words, and a copy made under the old choice is replaced at once.
    func testAChangedChoiceReplacesTheCopyAtOnce() async {
        copy = "all"
        let (connector, socket) = await ready()
        connector.setKeepsCopy(true)
        await settle()
        copy = "few"
        connector.settings.rule = ClaudeAccessRule(mode: .onlyShared, sharedLabel: "ai")
        connector.ruleChanged()
        await settle()
        XCTAssertEqual(socket.last("hello")?["sees"], "Only tasks with @ai")
        XCTAssertEqual(socket.last("copy")?["text"], "few")
    }

    // MARK: The words

    func testThePageSaysHowItStands() {
        let now = Date(timeIntervalSince1970: 1_798_400_000)
        let address = link.url("/mcp")
        func line(_ state: ClaudeAccountConnector.State, _ status: ConnectorStatus? = nil) -> ClaudeAccountWords.Line { ClaudeAccountWords.line(state, status: status, now: now) }
        XCTAssertEqual(line(.connecting).title, "Connecting…")
        XCTAssertEqual(line(.ready, ConnectorStatus(address: address)).title, "Ready")
        XCTAssertEqual(line(.ready, ConnectorStatus(address: address, apps: [.init(name: "Claude", lastUsedAt: now.addingTimeInterval(-300))])),
                       .init(title: "Connected to Claude", detail: "Last used 5 min ago"))
        XCTAssertTrue(line(.trouble(.relayTooOld)).trouble)
        XCTAssertTrue(line(.trouble(.relayTooOld)).detail?.contains("setup.sh") == true)
        // Every trouble has words of its own, and none speaks of the ring's captures.
        for problem in [StreamInboxProblem.notALink, .offline, .unreachable, .timedOut, .keyRefused, .notARelay, .relayTrouble(500), .unreadable,
                        .keychain, .keyUnavailable, .relayTooOld, .storeUnavailable, .notSaved(1), .openTwice] {
            let words = ClaudeAccountWords.words(problem)
            XCTAssertFalse(words.isEmpty || words.localizedCaseInsensitiveContains("capture"), words)
        }
        let code = ConnectorCode(code: "K7MP-2QXW", expiresAt: now.addingTimeInterval(541))
        XCTAssertEqual(ClaudeAccountWords.codeLeft(code, relay: "relay.example.workers.dev", now: now),
                       "Type this only on the page at relay.example.workers.dev. 10 minutes left.")
        XCTAssertTrue(ClaudeAccountWords.codeLeft(code, relay: nil, now: now.addingTimeInterval(500)).hasSuffix("1 minute left."))
        XCTAssertTrue(ClaudeAccountWords.codeLeft(code, relay: nil, now: now.addingTimeInterval(600)).contains("run out"))
    }

    func testTwoDevicesThatDifferAreNamed() {
        let words = ClaudeAccountWords.differs(.init(device: "iPhone-2", platform: "iOS", sees: "Only tasks with @claude"))
        XCTAssertEqual(words.title, "Your iPhone lets Claude see something else")
        XCTAssertTrue(words.detail?.contains("“Only tasks with @claude”") == true)
    }
}
