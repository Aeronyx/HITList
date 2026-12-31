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
        /// How many wait for a later time: before time passes, a test makes sure that whoever is to notice it has gone to sleep.
        var asleep: Int { sleepers.count }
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
        /// Nothing said is on its way before the socket is open, or while the line is full: until it closes, for a relay that never
        /// answers (seen with URLSession's own, whose `send` waits for the handshake).
        var isStuck = false { didSet { if !isStuck { let held = stuck; stuck = []; held.forEach { $0.resume() } } } }
        /// What is said is lost on the way, and nothing says so: a line that died unnoticed.
        var isDeaf = false
        /// It welcomes whoever says hello, as a relay that is well does.
        var welcomesAll = false
        /// Each word as it arrives.
        var onHeard: (String) -> Void = { _ in }
        private(set) var lost: [String] = []
        private var stuck: [CheckedContinuation<Void, Never>] = []
        private var waiting: [String] = []
        private var receiver: CheckedContinuation<String, Error>?

        init(_ request: URLRequest) { self.request = request }
        func open() { isOpen = true }
        func send(_ text: String) async throws {
            if isStuck { await withCheckedContinuation { stuck.append($0) } }
            if isClosed { throw StreamInboxProblem.unreachable }
            guard !isDeaf else { return lost.append(text) }
            sent.append(text)
            onHeard(text)
            if text == ConnectorAPI.ping, answersPings { Task { await say(ConnectorAPI.pong) } }
            if welcomesAll, field(text, "type") == "hello" { Task { await say(#"{"type":"welcome","want":[]}"#) } }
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
            isStuck = false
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
    /// How long iCloud lets a change of Claude's wait.
    private var iCloudTakes: Duration = .zero
    private var hasRelay = true
    private var refuses: StreamInboxProblem?
    /// The next sockets' relay takes the connection and never answers it.
    private var isMute = false
    private var answers: (ConnectorCall) -> MCPToolResult = { _ in MCPToolResult(text: "{}") }
    private var onCall: () -> Void = {}
    private var onCopy: () -> Void = {}
    /// What a new socket is made with.
    private var onSocket: (PretendSocket) -> Void = { _ in }
    private let link = InboxLink("https://relay.example.workers.dev/#0123456789abcdef0123456789abcdef")!

    override func setUp() async throws {
        suite = "account-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        time = ManualTime()
        sockets = []; done = []; copy = nil; iCloud = 0; iCloudTakes = .zero; hasRelay = true; refuses = nil; isMute = false; onCall = {}; onCopy = {}; onSocket = { _ in }
        PretendConnectorRelay.status = nil
        PretendConnectorRelay.asked = 0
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
                socket.isStuck = isMute
                onSocket(socket)
                sockets.append(socket)
                return socket
            },
            perform: { [unowned self] call in
                done.append(call.id)
                onCall()
                return answers(call)
            },
            copyText: { [unowned self] in onCopy(); return copy }, reachICloud: { [unowned self] in iCloud += 1; if iCloudTakes > .zero { await time.sleep(iCloudTakes) } }, standsInTheBackground: stands,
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

    /// The relay's answers to Settings come by way of URLSession, which takes the time it takes.
    private func until(_ what: String, _ isSo: () -> Bool) async {
        for _ in 0..<2_000 where !isSo() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isSo(), what)
    }

    /// The relay as Settings sees it: with an app signed in, or none, and with a copy, or none.
    private func relayHas(app: Bool, copy: Bool = true) {
        PretendConnectorRelay.status = """
            {"address":"https://relay.example.workers.dev/mcp","apps":[\(app ? #"{"name":"Claude"}"# : "")],"devices":[],
             "copy":\(copy ? #"{"asOf":"2026-12-27T14:00:00Z","characters":3}"# : "null"),"waiting":0}
            """
    }

    /// What `socket` was told of the copy, one after another: its text, or nil for "there is none".
    private func copies(_ socket: PretendSocket) -> [String?] {
        socket.sent.filter { socket.field($0, "type") == "copy" }.map { socket.field($0, "text") }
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
        relayHas(app: true)
        copy = "one"
        let (connector, socket) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["one"] }
        connector.setOn(false)
        XCTAssertEqual(connector.state, .off)
        await settle()
        XCTAssertEqual(copies(socket), ["one", nil])
        XCTAssertEqual(socket.kinds.suffix(4), ["copy", "ping", "hello", "bye"])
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

    func testTheCopyIsSentOnlyWhenAskedForAndWhenSomethingChanged() async {
        relayHas(app: true)
        copy = "one"
        var made = 0
        onCopy = { made += 1 }
        let (connector, socket) = await ready()
        await time.pass(20)
        XCTAssertEqual(made, 0, "nor is it made: with thousands of tasks that takes its time")
        connector.setKeepsCopy(true)
        await until("asked for, it is there") { copies(socket) == ["one"] }
        await time.pass(600, step: 5)
        XCTAssertEqual(copies(socket), ["one"], "nothing changed")
        copy = "two"
        for _ in 0..<5 { connector.tasksChanged(); await time.pass(2) }
        XCTAssertEqual(copies(socket), ["one"], "not in the middle of a run of changes")
        await time.pass(20)
        await until("once it is quiet") { copies(socket) == ["one", "two"] }
        // The line breaks and is there again: the relay has the copy.
        await socket.end(.unreachable)
        await time.pass(1.5)
        await sockets.last?.welcome()
        await time.pass(20)
        XCTAssertEqual(copies(sockets.last!), [])
        XCTAssertEqual(made, 2)
        connector.setKeepsCopy(false)
        await settle()
        XCTAssertEqual(copies(sockets.last!), [nil])
    }

    /// The tips' store and the sync engine's books post `didSave` as the tasks' own does.
    func testOnlyAChangeOfTheTasksMakesANewCopy() async throws {
        relayHas(app: true)
        copy = "one"
        var made = 0
        onCopy = { made += 1 }
        let tasks = ModelContainerFactory.preview(), other = ModelContainerFactory.preview()
        let (connector, socket) = await ready()
        connector.hearChanges(of: tasks)
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["one"] }
        other.mainContext.insert(TaskItem(title: "In another store"))
        try other.mainContext.save()
        await time.pass(30)
        XCTAssertEqual(made, 1)
        copy = "two"
        tasks.mainContext.insert(TaskItem(title: "Milk"))
        try tasks.mainContext.save()
        await time.pass(16)
        await until("one of the person's own") { copies(socket) == ["one", "two"] }
        copy = "three"
        NotificationCenter.default.post(name: .cloudKitImportSucceeded, object: nil)
        await time.pass(16)
        await until("and one that iCloud brought") { copies(socket) == ["one", "two", "three"] }
    }

    /// The choice of what Claude sees changes: the relay hears the words, a copy made under the old choice goes at once, and the next
    /// follows when this one has stood for a little.
    func testAChangedChoiceReplacesTheCopy() async {
        relayHas(app: true)
        copy = "all"
        let (connector, socket) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["all"] }
        copy = "few"
        connector.settings.rule = ClaudeAccessRule(mode: .onlyShared, sharedLabel: "ai")
        connector.ruleChanged()
        await settle()
        XCTAssertEqual(socket.last("hello")?["sees"], "Only tasks with @ai")
        XCTAssertEqual(copies(socket), ["all", nil])
        await time.pass(16)
        await until("the next one is there") { copies(socket) == ["all", nil, "few"] }
    }

    /// The choice changed while the relay couldn't be told: the copy made under the old one goes first of all.
    func testACopyMadeUnderAnotherChoiceGoesFirstOfAll() async {
        relayHas(app: true)
        copy = "all"
        let (connector, first) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(first) == ["all"] }
        refuses = .unreachable
        await first.end(.unreachable)
        connector.settings.rule = ClaudeAccessRule(mode: .onlyShared, sharedLabel: "ai")
        connector.ruleChanged()
        await time.pass(5)
        refuses = nil
        connector.hurry()
        await settle()
        await sockets.last?.welcome()
        XCTAssertEqual(copies(sockets.last!), [nil])
    }

    // MARK: Whatever happens, it is there in the end (review 225)

    /// An app left while its socket is still being opened, to a relay that takes the connection and says nothing: a farewell to that
    /// one waited for a handshake that never came, and HITList was not there again until it was started anew.
    func testLeftWhileTheRelaySaysNothingItIsThereAgain() async {
        isMute = true
        let connector = connector(stands: false)
        connector.sceneChanged(inFront: true)
        await settle()
        XCTAssertEqual(sockets.count, 1)
        connector.sceneChanged(inFront: false)
        await settle()
        XCTAssertTrue(sockets[0].isClosed, "nobody is there to say goodbye to")
        isMute = false
        connector.sceneChanged(inFront: true)
        await time.pass(10)
        XCTAssertEqual(sockets.count, 2)
        await sockets.last?.welcome()
        XCTAssertEqual(connector.state, .ready)
    }

    /// The same with a line that is full: what was said last never went out, nor does the farewell.
    func testSwitchedOffWhileTheLineIsFullItIsThereAgain() async {
        let (connector, socket) = await ready()
        socket.isStuck = true
        connector.settings.isAccountOn = false
        connector.refresh()
        await time.pass(10)
        XCTAssertTrue(socket.isClosed, "a farewell has its time")
        connector.settings.isAccountOn = true
        connector.refresh()
        await time.pass(5)
        XCTAssertEqual(sockets.count, 2)
        await sockets.last?.welcome()
        XCTAssertEqual(connector.state, .ready)
    }

    /// A relay in trouble that welcomes a device and closes at once, each time: once a second for ever is 86,000 requests a day, of the
    /// 100,000 its free plan has for the ring too.
    func testARelayThatClosesEverySocketIsAskedEverMoreRarely() async {
        let connector = connector()
        connector.refresh()
        await settle()
        for _ in 0..<1_200 {
            if let last = sockets.last, !last.isClosed {
                await last.welcome()
                last.close()
            }
            await time.pass(1, step: 1)
        }
        XCTAssertLessThan(sockets.count, 15, "twenty minutes of it")
        guard case .trouble = connector.state else { return XCTFail("the page says so: \(connector.state)") }
        // One that stood for a while and closed is opened again at once, without a word.
        connector.hurry()
        await settle()
        await sockets.last?.welcome()
        await time.pass(600, step: 5)
        let before = sockets.count
        sockets.last?.close()
        await settle()
        XCTAssertEqual(connector.state, .connecting)
        await time.pass(1.5)
        XCTAssertEqual(sockets.count, before + 1)
    }

    /// Everything that can happen to it, in any order: the switches, the app, the relay, the line, pushes, sleep, calls. Whatever came
    /// before, once all is well it is there with one socket, and once it is off nothing is open and the relay has no copy of its. On the
    /// way there are never two sockets, and no call is done twice.
    func testWhateverComesFirstItIsThereInTheEnd() async {
        // More of them on demand (`TEST_RUNNER_HITLIST_LIVES=500`, from the hundredth on).
        var lives: Range<Int> = 1..<TestDepth.of(3, whole: 6)
        if let more = ProcessInfo.processInfo.environment["HITLIST_LIVES"].flatMap({ Int($0) }) { lives = 100..<(100 + more) }
        for seed in lives {
            for stands in [true, false] { await anyLife(seed: UInt64(seed), stands: stands) }
        }
    }

    private func anyLife(seed: UInt64, stands: Bool) async {
        var random = TaskActions.SeedRandom(seed: seed)
        var story: [String] = [], copyThere: String?, isWell = true, calls = 0
        sockets = []; done = []; refuses = nil; isMute = false; hasRelay = true; copy = "0"; iCloudTakes = .zero
        relayHas(app: true)
        onSocket = { socket in
            socket.welcomesAll = isWell
            socket.onHeard = { if socket.field($0, "type") == "copy" { copyThere = socket.field($0, "text") } }
        }
        let connector = connector(stands: stands)
        connector.settings.keepsAccountCopy = false
        connector.settings.copyOut = nil
        connector.refresh()
        func isRight(_ what: String) {
            XCTAssertLessThanOrEqual(sockets.filter { $0.isOpen && !$0.isClosed }.count, 1, "seed \(seed) \(stands): two sockets after \(what): \(story)")
            XCTAssertEqual(Set(done).count, done.count, "seed \(seed) \(stands): done twice: \(story)")
        }
        for _ in 0..<40 {
            let event = random.next(18)
            story.append("\(event)")
            switch event {
            case 0: connector.setOn(false)
            case 1, 2: connector.setOn(true)
            case 3: connector.settings.isAllowed.toggle(); connector.refresh()
            case 4: connector.setKeepsCopy(random.next(3) > 0)
            case 5: copy = "\(story.count)"; connector.tasksChanged()
            case 6: connector.settings.rule = ClaudeAccessRule(mode: random.next(2) == 0 ? .onlyShared : .allExceptHidden); connector.ruleChanged()
            case 7: connector.sceneChanged(inFront: random.next(2) == 0)
            case 8: _ = Task { await connector.handleWakePush() }
            case 9: connector.hurry()
            case 10: connector.doze()
            case 11: refuses = random.next(2) == 0 ? .unreachable : nil
            case 12: isMute = random.next(2) == 0
            case 13: isWell = random.next(3) > 0; sockets.last?.welcomesAll = isWell
            case 14: if let last = sockets.last, !last.isClosed { if random.next(2) == 0 { last.isDeaf = true } else { last.isStuck = true } }
            case 15: if let last = sockets.last, !last.isClosed { await last.end(random.next(4) == 0 ? .openTwice : .unreachable) }
            case 16: hasRelay = random.next(3) > 0; connector.refresh()
            default:
                if let last = sockets.last, !last.isClosed, !last.isStuck, !last.isDeaf {
                    calls += 1
                    await last.offer("\(calls)", readOnly: random.next(2) == 0)
                    if last.last("take")?["id"]?.stringValue == "\(calls)" { await last.go("\(calls)") }
                }
            }
            let seconds = [0.25, 1, 5, 20, 90][random.next(5)]
            await time.pass(seconds, step: max(0.25, seconds / 16))
            isRight("event \(event)")
        }
        // All is well again, and somebody comes by.
        refuses = nil; isMute = false; hasRelay = true; isWell = true
        if let last = sockets.last, !last.isClosed { last.isStuck = false; last.welcomesAll = true }
        connector.settings.isAllowed = true
        connector.settings.keepsAccountCopy = true
        copy = "the last"
        connector.setOn(true)
        connector.sceneChanged(inFront: true)
        connector.tasksChanged()
        connector.hurry()
        for _ in 0..<400 where connector.state != .ready || copyThere != "the last" { await time.pass(1, step: 1); try? await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(connector.state, .ready, "seed \(seed) \(stands): \(story)")
        XCTAssertEqual(copyThere, "the last", "seed \(seed) \(stands): \(story)")
        isRight("all")
        connector.setOn(false)
        for _ in 0..<400 where copyThere != nil || sockets.contains(where: { !$0.isClosed }) { await time.pass(1, step: 1) }
        XCTAssertEqual(connector.state, .off, "seed \(seed) \(stands): \(story)")
        XCTAssertNil(copyThere, "seed \(seed) \(stands): the copy is still there: \(story)")
        XCTAssertNil(connector.settings.copyOut, "seed \(seed) \(stands): \(story)")
        XCTAssertTrue(sockets.allSatisfy(\.isClosed), "seed \(seed) \(stands): \(story)")
    }

    // MARK: The iPhone's seconds (review 225)

    /// iOS suspends the app as soon as the push's handler has answered: what is said last must be out by then.
    func testTheFarewellIsOutBeforeTheAppIsSuspended() async {
        let connector = connector(stands: false)
        var isOver = false
        let push = Task { await connector.handleWakePush(); isOver = true }
        await settle()
        await sockets[0].welcome()
        await time.pass(ClaudeAccountConnector.lingers - 1)
        sockets[0].isStuck = true
        await time.pass(2)
        XCTAssertFalse(isOver, "the farewell isn't out yet")
        sockets[0].isStuck = false
        await time.pass(1)
        await push.value
        XCTAssertEqual(sockets[0].kinds.last, "bye")
        XCTAssertTrue(sockets[0].isClosed)
    }

    /// Woken where the signal is weak: the relay waits 35 seconds for a device, and one that takes ten to be there isn't gone after nine.
    func testWokenOnAWeakSignalItWaitsForItsSocket() async {
        let connector = connector(stands: false)
        let push = woken(connector)
        await time.pass(10)
        await sockets[0].welcome()
        await sockets[0].offer("a")
        await sockets[0].go("a")
        XCTAssertEqual(done, ["a"])
        await time.pass(20)
        await push.value
        XCTAssertTrue(sockets[0].isClosed)
    }

    /// The next question's push comes as it is about to leave: it stays for that one, and still leaves in time.
    func testASecondPushIsAnsweredToo() async {
        let connector = connector(stands: false)
        let started = time.now
        let push = woken(connector)
        await settle()
        await sockets[0].welcome()
        await time.pass(ClaudeAccountConnector.lingers - 1)
        await woken(connector).value
        await time.pass(4)
        await sockets[0].offer("b", readOnly: true)
        await sockets[0].go("b")
        XCTAssertEqual(done, ["b"])
        await time.pass(20)
        await push.value
        XCTAssertLessThan(time.now.timeIntervalSince(started), 40)
        XCTAssertTrue(sockets[0].isClosed)
    }

    /// iOS gives a push thirty seconds, a launch that has to come first among them, and then ends the app (a simulator's runningboardd:
    /// "invalidationDuration:30.00 … endPolicy: InvalidateAndTerminateProcess"). Whatever Claude asks, and however slow the relay or iCloud
    /// is, it is over well before that, iCloud's part too, and no socket is left standing.
    func testWokenItIsOverInTimeWhateverHappens() async {
        enum Trouble: CaseIterable {
            case nothing, aChangeEachSecond, aQuestionEachSecond, aChangeAtTheLastMoment, noAnswer, refused, closedEachTime, aLineThatFills, aDeadLine

            /// Whether Claude asks for something in this second.
            @MainActor
            func isAsked(_ second: Int) -> Bool {
                switch self {
                case .nothing: return second == 1
                case .aChangeAtTheLastMoment: return second == Int(ClaudeAccountConnector.servesAtMost) - 1
                default: return true
                }
            }
        }
        for trouble in Trouble.allCases {
            sockets = []; iCloud = 0; copy = "one"
            iCloudTakes = .seconds(1_000)
            refuses = trouble == .refused ? .relayTrouble(503) : nil
            isMute = trouble == .noAnswer
            onCall = { [unowned self] in copy = (copy ?? "") + "+" }
            let connector = connector(stands: false)
            connector.settings.keepsAccountCopy = true
            let started = time.now
            var took: TimeInterval?
            let push = Task { await connector.handleWakePush(); took = time.now.timeIntervalSince(started) }
            for second in 0..<40 {
                await settle()
                if let socket = sockets.last, !socket.isClosed, !isMute {
                    if !socket.kinds.contains("ping"), socket.kinds.last == "hello" { await socket.welcome() }
                    if trouble == .closedEachTime { socket.close() }
                    if trouble == .aLineThatFills, second == 6 { socket.isStuck = true }
                    if trouble == .aDeadLine, second == 6 { socket.isDeaf = true }
                    if trouble.isAsked(second), !socket.isStuck {
                        await socket.offer("\(trouble) \(second)", readOnly: trouble == .aQuestionEachSecond)
                        await socket.go("\(trouble) \(second)")
                        if trouble != .aQuestionEachSecond { connector.tasksChanged() }
                    } else if trouble == .aChangeAtTheLastMoment {
                        // Kept here by questions until then.
                        await socket.offer("q\(second)", readOnly: true)
                        await socket.go("q\(second)")
                    }
                }
                await time.pass(1, step: 0.25)
            }
            XCTAssertNotNil(took, "\(trouble): never over")
            XCTAssertLessThanOrEqual(took ?? 0, ClaudeAccountConnector.wokenAtMost, "\(trouble)")
            XCTAssertTrue(sockets.allSatisfy(\.isClosed), "\(trouble): a socket is left standing")
            if took != nil { await push.value }
        }
    }

    /// Apple keeps only the last push for an iPhone that was away. After the ring's, a change that waits is made too; nothing waits, and
    /// nothing is opened.
    func testTheRingsPushFindsAChangeThatWaits() async {
        let connector = connector(stands: false)
        PretendConnectorRelay.status = #"{"address":"https://relay.example.workers.dev/mcp","waiting":0}"#
        await connector.handlePush(isOurs: false)
        XCTAssertEqual(PretendConnectorRelay.asked, 1)
        XCTAssertEqual(sockets.count, 0)
        PretendConnectorRelay.status = #"{"address":"https://relay.example.workers.dev/mcp","waiting":1}"#
        let push = Task { await connector.handlePush(isOurs: false) }
        await until("it comes for it") { sockets.count == 1 }
        await sockets[0].welcome()
        await sockets[0].offer("a")
        await sockets[0].go("a")
        XCTAssertEqual(done, ["a"])
        await time.pass(ClaudeAccountConnector.wokenAtMost)
        await push.value
        XCTAssertTrue(sockets[0].isClosed)
        // Off, or in front, the ring's push is the ring's alone.
        connector.sceneChanged(inFront: true)
        await connector.handlePush(isOurs: false)
        connector.settings.isAccountOn = false
        connector.sceneChanged(inFront: false)
        await connector.handlePush(isOurs: false)
        XCTAssertEqual(PretendConnectorRelay.asked, 2)
    }

    // MARK: What a change's answer says (review 225)

    /// Fifty tasks with long descriptions were added, and the answer that says so is too long: told to ask for fewer, Claude would add them again.
    func testAChangeWhoseAnswerIsTooLongIsNotSaidToHaveFailed() async throws {
        let (_, socket) = await ready()
        answers = { _ in MCPToolResult(text: String(repeating: "x", count: ConnectorAPI.maxAnswer + 1)) }
        await socket.offer("a")
        await socket.go("a")
        XCTAssertEqual(done, ["a"])
        let said = try XCTUnwrap(socket.last("result"))
        XCTAssertEqual(said["isError"], false)
        XCTAssertTrue(said["text"]?.stringValue?.contains("Don't ask for it again") == true, "\(said)")
    }

    // MARK: The copy's life (review 225)

    /// Two devices, one relay, one copy: the iPhone, whose switch for it was never touched, took the Mac's away each time it was opened.
    func testADeviceThatKeepsNoCopySaysNothingOfOne() async {
        let (connector, socket) = await ready()
        await time.pass(20)
        connector.tasksChanged()
        await time.pass(20)
        XCTAssertEqual(copies(socket), [])
    }

    /// The page: "Turning this off deletes the copy." The line had died unnoticed, so the relay never heard it.
    func testACopyIsTakenBackAlsoWhenTheRelayDidNotHearItTheFirstTime() async {
        relayHas(app: true)
        copy = "one"
        let (connector, first) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(first) == ["one"] }
        first.isDeaf = true
        connector.setKeepsCopy(false)
        await time.pass(60)
        XCTAssertTrue(first.isClosed)
        XCTAssertEqual(sockets.count, 2)
        await sockets.last?.welcome()
        await time.pass(20)
        XCTAssertEqual(copies(sockets[1]), [nil], "said again, over a line that lives")
    }

    /// A change the relay never heard of is said again too, not only with the next one.
    func testACopyTheRelayDidNotHearIsSaidAgain() async {
        relayHas(app: true)
        copy = "one"
        let (connector, first) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(first) == ["one"] }
        copy = "two"
        first.isDeaf = true
        connector.tasksChanged()
        await time.pass(16)
        await until("it was said") { first.lost.contains { first.field($0, "text") == "two" } }
        await time.pass(60)
        await sockets.last?.welcome()
        await time.pass(16)
        await until("and again") { copies(sockets.last!) == ["two"] }
    }

    /// Off means off, and nobody reads on: switched off while the relay can't be reached, HITList takes the copy back as soon as it can, and does
    /// nothing else there.
    func testSwitchedOffWithNoRelayInReachTheCopyIsTakenBackLater() async {
        relayHas(app: true)
        copy = "one"
        let (connector, first) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(first) == ["one"] }
        refuses = .unreachable
        await first.end(.unreachable)
        connector.setOn(false)
        await time.pass(120, step: 1)
        XCTAssertEqual(connector.state, .off)
        // Started anew meanwhile, and the relay is there again.
        refuses = nil
        connector.hurry()
        await time.pass(1)
        let last = sockets.last!
        await last.welcome()
        await last.offer("a")
        XCTAssertEqual(copies(last), [nil])
        XCTAssertFalse(last.kinds.contains("take"), "it asks for nothing to do")
        await time.pass(1)
        XCTAssertTrue(last.isClosed)
        XCTAssertEqual(connector.state, .off)
        let count = sockets.count
        await time.pass(3_600, step: 5)
        connector.hurry()
        await settle()
        XCTAssertEqual(sockets.count, count, "and then nothing is open and nothing is said")
    }

    /// Disconnected from its relay on the Stream ring's page, this device could never take its copy back.
    func testADeviceThatLeavesItsRelayTakesItsCopyAlong() async {
        relayHas(app: true)
        copy = "one"
        let (connector, socket) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["one"] }
        hasRelay = false
        connector.refresh()
        await time.pass(1)
        XCTAssertEqual(copies(socket), ["one", nil])
        XCTAssertEqual(socket.kinds.last { $0 != "ping" }, "bye")
        XCTAssertTrue(socket.isClosed)
        XCTAssertEqual(connector.state, .noRelay)
    }

    /// "The copy on your relay is deleted", says the question before Disconnect: the next change brought it back, with no app signed in.
    func testAfterDisconnectNoCopyIsLeftUntilAnAppIsThere() async {
        relayHas(app: true)
        copy = "one"
        let (connector, socket) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["one"] }
        relayHas(app: false, copy: false)
        await connector.disconnectApps()
        let asked = PretendConnectorRelay.asked
        copy = "two"
        connector.tasksChanged()
        await time.pass(16)
        await until("the relay was asked who is there") { PretendConnectorRelay.asked > asked }
        for _ in 0..<20 { await settle(); try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(copies(socket), ["one"])
        relayHas(app: true, copy: false)
        await connector.refreshStatus()
        await time.pass(16)
        await until("connected again, it is kept again") { copies(socket) == ["one", "two"] }
    }

    /// The label that hides is a name one types: "privat", for a moment, hides nothing.
    func testNoCopyIsMadeUnderAChoiceThatIsStillBeingTyped() async {
        relayHas(app: true)
        copy = "without the private ones"
        let (connector, socket) = await ready()
        connector.settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["without the private ones"] }
        copy = "ALL"
        for name in ["privat", "priva", "privat"] {
            connector.settings.rule = ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: name)
            connector.ruleChanged()
            await time.pass(1)
        }
        copy = "without the private ones"
        connector.settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        connector.ruleChanged()
        await time.pass(20)
        await until("made under the choice that stands") { copies(socket).count > 1 && socket.last("copy")?["text"] == "without the private ones" }
        XCTAssertFalse(copies(socket).contains("ALL"), "\(copies(socket))")
    }

    /// What Claude changed while the iPhone was awake for it is in the copy it leaves behind: the next question may find nobody there.
    func testWhatClaudeChangedInTheBackgroundIsInTheCopy() async {
        relayHas(app: true)
        copy = "one"
        let connector = connector(stands: false)
        connector.settings.keepsAccountCopy = true
        let push = woken(connector)
        await settle()
        await sockets[0].welcome()
        onCall = { [unowned self] in copy = "one and two"; connector.tasksChanged() }
        await sockets[0].offer("a")
        await sockets[0].go("a")
        for _ in 0..<400 where !sockets[0].isClosed { await time.pass(0.25); try? await Task.sleep(for: .milliseconds(5)) }
        await push.value
        XCTAssertEqual(copies(sockets[0]).last, "one and two")
        XCTAssertEqual(sockets[0].kinds.last { $0 != "ping" }, "bye")
    }

    /// The lid is closed a moment after a change: that is what the copy is for.
    func testAMacThatSleepsLeavesACopyOfNow() async {
        relayHas(app: true)
        copy = "one"
        let (connector, socket) = await ready()
        connector.setKeepsCopy(true)
        await until("the copy is there") { copies(socket) == ["one"] }
        copy = "two"
        connector.tasksChanged()
        await time.pass(3)
        connector.doze()
        await until("what changed is in it") { copies(socket) == ["one", "two"] }
        XCTAssertTrue(socket.kinds.contains("bye"))
    }

    // MARK: The page (review 225)

    /// The relay was updated, as the page asked: the page hears that it is well, and the socket waited out its five minutes.
    func testARelayThatIsWellAgainIsNotWaitedFor() async {
        refuses = .relayTooOld
        let connector = connector()
        connector.refresh()
        await time.pass(1_800, step: 5)
        XCTAssertEqual(connector.state, .trouble(.relayTooOld))
        let before = sockets.count
        refuses = nil
        relayHas(app: false)
        await connector.refreshStatus()
        await settle()
        XCTAssertEqual(sockets.count, before + 1)
    }

    /// A page left open, its window put away perhaps, asked the relay every four seconds until an app had signed in: 21,600 times a day,
    /// each of which keeps the relay's object in memory, whose time is counted.
    func testAPageLeftOpenAsksTheRelayNowAndThen() async {
        PretendConnectorRelay.status = #"{"address":"https://relay.example.workers.dev/mcp","waiting":$ASKED}"#
        let connector = connector()
        func asked(in seconds: Int, isLookedAt: Bool) async -> Int {
            let before = PretendConnectorRelay.asked, others = time.asleep
            var hasEnded = false
            let following = Task {
                await connector.follow(isLookedAt: isLookedAt)
                hasEnded = true
            }
            // Time stands still while the relay answers, and until the page waits for its next time: on a slow machine it passed unseen.
            func rests() -> Bool { connector.status?.waiting == PretendConnectorRelay.asked && (hasEnded || time.asleep > others) }
            await until("the first answer") { PretendConnectorRelay.asked == before + 1 && rests() }
            for _ in 0..<seconds {
                await time.pass(1, step: 1)
                await until("an answer") { rests() }
            }
            following.cancel()
            await time.pass(30, step: 30)
            await following.value
            return PretendConnectorRelay.asked - before
        }
        let away = await asked(in: 120, isLookedAt: false)
        XCTAssertEqual(away, 1)
        let there = await asked(in: 119, isLookedAt: true)
        XCTAssertTrue((3...4).contains(there), "\(there)")
        // With a code on the page an app may sign in at any moment, whichever window is in front, until it has run out.
        PretendConnectorRelay.code = #"{"code":"K7MP-2QXW","expiresAt":"\#(time.now.addingTimeInterval(60).formatted(.iso8601))"}"#
        await connector.makeCode()
        XCTAssertNotNil(connector.code)
        let connecting = await asked(in: 120, isLookedAt: false)
        XCTAssertTrue((12...17).contains(connecting), "\(connecting)")
        XCTAssertNil(connector.code)
    }

    /// "Disconnect Claude" that didn't reach the relay: nothing tries it again, so the page doesn't say that something does, and says it there.
    func testWhatDidNotWorkIsSaidWhereItWasAskedFor() async {
        PretendConnectorRelay.status = nil
        PretendConnectorRelay.code = "{}"
        let connector = connector()
        await connector.disconnectApps()
        XCTAssertEqual(connector.failure, .init(asked: .disconnect, problem: .relayTooOld))
        await connector.makeCode()
        XCTAssertEqual(connector.failure, .init(asked: .code, problem: .unreadable))
        XCTAssertNil(connector.problem)
        for problem in [StreamInboxProblem.unreachable, .timedOut, .relayTrouble(500), .offline] {
            for asked in [ClaudeAccountConnector.Failure.Asked.code, .disconnect] {
                let line = ClaudeAccountWords.line(.init(asked: asked, problem: problem))
                XCTAssertTrue(line.trouble)
                XCTAssertTrue(line.detail?.hasSuffix("Try again.") == true, "\(line)")
                XCTAssertFalse(line.detail?.contains("keeps trying") == true, "\(line)")
            }
        }
        connector.forgetCode()
        XCTAssertNil(connector.failure)
    }

    /// Switched off, this device is no more said to let Claude see something else than the others.
    func testSwitchedOffItSaysThatItShowsNothing() async {
        let (connector, socket) = await ready()
        XCTAssertNotEqual(socket.last("hello")?["sees"], "")
        connector.setOn(false)
        await settle()
        XCTAssertEqual(socket.last("hello")?["sees"], "")
        XCTAssertEqual(socket.kinds.last, "bye")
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
        // One question without an answer, over a socket that stands, is nothing to alarm anybody with.
        let status = ConnectorStatus(address: address, apps: [.init(name: "Claude")])
        XCTAssertEqual(ClaudeAccountWords.line(.ready, status: status, problem: .timedOut, now: now).title, "Connected to Claude")
        XCTAssertEqual(ClaudeAccountWords.line(.ready, status: nil, problem: .timedOut, now: now).title, "Not connected", "no address to show, and that is why")
        XCTAssertEqual(ClaudeAccountWords.line(.connecting, status: status, problem: .offline, now: now).detail, "This device is offline.")
        XCTAssertTrue(line(.trouble(.relayTooOld)).trouble)
        XCTAssertTrue(line(.trouble(.relayTooOld)).detail?.contains("setup.sh") == true)
        // Every trouble has words of its own, and none speaks of the ring's captures.
        for problem in [StreamInboxProblem.notALink, .offline, .unreachable, .timedOut, .keyRefused, .notARelay, .relayTrouble(500), .unreadable,
                        .keychain, .keyUnavailable, .relayTooOld, .storeUnavailable, .notSaved(1), .openTwice] {
            let words = ClaudeAccountWords.words(problem)
            XCTAssertFalse(words.isEmpty || words.localizedCaseInsensitiveContains("capture"), words)
        }
        XCTAssertEqual(ClaudeAccountWords.waiting(1, isReady: true), "1 change waits and will be made in a moment")
        XCTAssertEqual(ClaudeAccountWords.waiting(2, isReady: false), "2 changes wait until HITList is connected")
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
