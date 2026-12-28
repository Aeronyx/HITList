import Foundation
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// HITList's side of the connector of the person's Claude account (round 42, brief 223): Claude, in Duet, on the web, on a
/// phone or on a Mac, asks the person's own relay, which asks this device over a socket it keeps open, and HITList does it
/// as it does for Claude Desktop: `ClaudeToolHandler` on the main context, under this device's own rule.
///
/// The Mac keeps the socket open while HITList runs. An iPhone or iPad does while the app is in front; in the background the
/// relay wakes it with the push the Stream ring uses (`handleWakePush`), and it answers for a few seconds. Off (the default),
/// or with no relay on this device (`StreamInbox`: the key is the same), nothing is open and nothing is said.
///
/// A call is done after the relay's `go` and never before, and once (`ConnectorSession`), so a change is never made by two
/// devices, nor by one that wakes with an old request in its hands.
@MainActor @Observable
final class ClaudeAccountConnector {
    private(set) static var shared: ClaudeAccountConnector?

    enum State: Equatable {
        case off
        /// Switched on, and no relay on this device.
        case noRelay
        case connecting
        /// The relay hears this device: Claude is answered here.
        case ready
        /// The iPhone's in the background: the relay wakes it.
        case asleep
        case trouble(StreamInboxProblem)
    }

    /// The relay as this device knows it.
    struct Relay: Equatable {
        var link: InboxLink
        var device: String
    }

    // What Settings shows.
    private(set) var state: State = .off
    private(set) var status: ConnectorStatus?
    private(set) var code: ConnectorCode?
    /// What went wrong with the last thing Settings asked for.
    private(set) var problem: StreamInboxProblem?
    /// The tool and the moment of the last call done here, for the page.
    private(set) var lastCallAt: Date?

    let settings: ClaudeSettings
    @ObservationIgnored private let relay: @MainActor () -> Relay?
    @ObservationIgnored private let client: StreamInboxClient
    @ObservationIgnored private let makeSocket: @MainActor (URLRequest) -> ConnectorSocket
    @ObservationIgnored private let perform: @MainActor (ConnectorCall) -> MCPToolResult
    @ObservationIgnored private let copyText: @MainActor () -> String?
    @ObservationIgnored private let reachICloud: @MainActor () async -> Void
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let sleep: @MainActor (Duration) async -> Void
    @ObservationIgnored private let log: @MainActor (String, SyncLogEntry.Level) -> Void
    /// The Mac's socket stands whether or not the app is in front; an iPhone's only then, or while it was woken.
    @ObservationIgnored private let standsInTheBackground: Bool

    @ObservationIgnored private var session = ConnectorSession()
    @ObservationIgnored private var socket: ConnectorSocket?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var isInFront = false
    @ObservationIgnored private var isWoken = false
    @ObservationIgnored private var isWelcome = false
    @ObservationIgnored private var heardAt = Date.distantPast
    /// How many messages came: whether one came since, whatever the clock says.
    @ObservationIgnored private var heard = 0
    @ObservationIgnored private var askedAt = Date.distantPast
    /// The Mac said it is going to sleep (`bye`), and hasn't said `hello` since.
    @ObservationIgnored private var isDozing = false
    /// A change was made since iCloud last had a moment of its own (the iPhone in the background).
    @ObservationIgnored private var owesICloud = false
    @ObservationIgnored private var sentCopy: Int?
    @ObservationIgnored private var copying: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var online: Bool?
    /// The app has had its first seconds (`install`); a test's connector is made settled.
    @ObservationIgnored private var isSettled = true

    /// A socket the relay says nothing on for this long is asked whether it is alive, which also keeps it open on the way:
    /// Cloudflare closes one that is silent for long, and does not say how long that is.
    static let pingAfter: Duration = .seconds(30)
    /// How long the answer to that, or the first word of a new socket, may take.
    static let answersWithin: Duration = .seconds(12)
    /// The pauses before the socket is opened again, one after another; the last repeats.
    static let pauses: [Duration] = [.seconds(1), .seconds(3), .seconds(10), .seconds(30), .seconds(120), .seconds(300)]
    /// Woken in the background: how long this device answers at the most, and how long it waits for the next question.
    /// iOS allows about thirty seconds, of which iCloud needs some for what was changed.
    static let servesAtMost: TimeInterval = 18
    static let lingers: TimeInterval = 9
    /// The copy follows a change once it has been quiet this long.
    static let copyAfter: Duration = .seconds(15)

    init(settings: ClaudeSettings = ClaudeSettings(), relay: @escaping @MainActor () -> Relay?, client: StreamInboxClient = .live(),
         makeSocket: @escaping @MainActor (URLRequest) -> ConnectorSocket = { RelaySocket($0) },
         perform: @escaping @MainActor (ConnectorCall) -> MCPToolResult, copyText: @escaping @MainActor () -> String? = { nil },
         reachICloud: @escaping @MainActor () async -> Void = {}, standsInTheBackground: Bool, clock: @escaping @MainActor () -> Date = Date.init,
         sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0, tolerance: $0 / 10) },
         log: @escaping @MainActor (String, SyncLogEntry.Level) -> Void = { line, level in
             CloudSyncMonitor.shared.write(.note, line, level: level, fields: ["via": "claude", "by": "account"])
         }) {
        self.settings = settings
        self.relay = relay
        self.client = client
        self.makeSocket = makeSocket
        self.perform = perform
        self.copyText = copyText
        self.reachICloud = reachICloud
        self.standsInTheBackground = standsInTheBackground
        self.clock = clock
        self.sleep = sleep
        self.log = log
    }

    // MARK: Starting (the app)

    /// From `HITListApp.init`, after the Stream ring's inbox, whose relay and key this uses.
    static func start(container: ModelContainer) {
        guard shared == nil else { return }
        let context = container.mainContext
        let settings = ClaudeSettings()
        #if os(macOS)
        let stands = true
        #else
        let stands = false
        #endif
        let connector = ClaudeAccountConnector(
            settings: settings,
            relay: {
                guard let inbox = StreamInbox.shared, let link = inbox.link, let device = inbox.deviceID else { return nil }
                return Relay(link: link, device: device)
            },
            perform: { call in
                guard !ModelContainerFactory.isRunningInMemory else { return .error(ClaudeAccountWords.noStore) }
                var handler = ClaudeToolHandler.live(context: context, rule: settings.rule, door: .account, mayOrganize: settings.mayOrganize)
                handler.wasAsked(at: call.moment(now: Date()))
                return handler.call(call.tool, call.arguments)
            },
            copyText: {
                guard !ModelContainerFactory.isRunningInMemory else { return nil }
                return try? ClaudeExport.copy(from: ClaudeToolHandler(context: context, rule: settings.rule, mayOrganize: settings.mayOrganize))
            },
            reachICloud: { await Self.letItReachICloud() }, standsInTheBackground: stands)
        shared = connector
        connector.install()
    }

    private func install() {
        isSettled = false
        let center = NotificationCenter.default
        #if os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hurry() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.doze() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hurry() }
        })
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
        #endif
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tasksChanged() }
        })
        watchNetwork()
        // Not while the app is being made: the relay's key is in the Keychain (`StreamInbox.link`), which nobody reads before
        // the first frame. An iPhone's scene comes in front meanwhile, or its push has asked already.
        Task { [weak self] in
            try? await Task.sleep(for: StreamInbox.launchDelay)
            self?.isSettled = true
            self?.refresh()
        }
    }

    /// `CloudSyncMonitor`'s word on the network, heard once a change and watched again.
    private func watchNetwork() {
        let monitor = CloudSyncMonitor.shared
        let now = withObservationTracking { monitor.isOnline } onChange: { [weak self] in
            Task { @MainActor in self?.watchNetwork() }
        }
        guard let now else { return }
        let cameBack = CloudSyncMonitor.networkCameBack(was: online, is: now)
        online = now
        if cameBack { hurry() }
    }

    // MARK: The switches

    /// Claude integration is on, and this one.
    var isOn: Bool { settings.isAllowed && settings.isAccountOn }

    func setOn(_ on: Bool) {
        settings.isAccountOn = on
        problem = nil
        refresh()
        if on { Task { await refreshStatus() } }
    }

    func setKeepsCopy(_ keeps: Bool) {
        settings.keepsAccountCopy = keeps
        sentCopy = nil
        Task {
            await sendCopy()
            await refreshStatus()
        }
    }

    /// Opens or closes the socket to match the switches, the relay and the app: after any of them changed.
    func refresh() {
        guard wanted != nil else { return close() }
        if running == nil {
            state = .connecting
            running = Task { [weak self] in await self?.keepOpen() }
        }
    }

    /// The relay to talk to now, if any.
    private var wanted: Relay? {
        guard isOn, isSettled || isWoken, standsInTheBackground || isInFront || isWoken else { return nil }
        return relay()
    }

    /// The state with no socket.
    private var restingState: State {
        guard isOn else { return .off }
        guard isSettled || isWoken else { return .connecting }
        guard relay() != nil else { return .noRelay }
        return .asleep
    }

    /// What changed Claude's sight on this device (the rule, a permission): the relay hears it, and the copy follows.
    func ruleChanged() {
        sentCopy = nil
        guard let socket, isWelcome, let relay = relay() else { return }
        Task {
            try? await socket.send(hello(relay).text)
            await sendCopy()
        }
    }

    // MARK: The socket

    /// Nothing is cancelled: the socket says its farewell and closes, its `receive` ends, and `keepOpen` finds that no relay
    /// is wanted (or, switched on again meanwhile, opens the next).
    private func close() {
        nap?.cancel()
        state = restingState
        guard let leaving = socket else { return }
        socket = nil
        isWelcome = false
        // Off means off: the copy goes with the switch, as far as the relay can still be told.
        let farewell = isOn ? [ConnectorReply.bye] : [.copy(asOf: clock(), text: nil), .bye]
        if !isOn { sentCopy = nil }
        Task {
            for word in farewell { try? await leaving.send(word.text) }
            leaving.close()
        }
    }

    /// Something says it may work now, or may have died unnoticed: an app that came forward, a Mac that woke, the network's
    /// return, a wake-up. A pause ends; a socket that stands is asked whether it is alive.
    func hurry() {
        refresh()
        nap?.cancel()
        guard let socket, isWelcome else { return }
        Task {
            await rise(socket)
            await check(socket)
        }
    }

    /// The Mac goes to sleep: the relay asks another device meanwhile, rather than wait for this one first. The socket is
    /// left as it is; it may outlive a short sleep.
    func doze() {
        guard let socket, isWelcome, !isDozing else { return }
        isDozing = true
        Task { try? await socket.send(ConnectorReply.bye.text) }
    }

    /// Awake again: whatever runs says so.
    private func rise(_ socket: ConnectorSocket) async {
        guard isDozing, let relay = relay() else { return }
        isDozing = false
        try? await socket.send(hello(relay).text)
    }

    private func keepOpen() async {
        var failures = 0
        while let relay = wanted {
            let ended = await talk(to: relay)
            guard wanted != nil else { break }
            // Another HITList on this device has the socket now: at once, the two would take it from each other for ever.
            let isTaken = ended.problem == .openTwice
            if ended.welcomed, !isTaken { failures = 0 }
            // One that had worked and closed is opened again without a word; what fails to open says why.
            state = ended.welcomed && !isTaken ? .connecting : .trouble(ended.problem)
            if !ended.welcomed, failures == 0 { log("Claude account: the relay wasn't reached (\(ended.problem))", .notice) }
            let pause = isTaken ? Self.pauses[Self.pauses.count - 1] : Self.pauses[min(failures, Self.pauses.count - 1)]
            failures += 1
            let sleep = sleep
            let napping = Task { await sleep(pause) }
            nap = napping
            await napping.value
        }
        running = nil
        state = restingState
    }

    private func hello(_ relay: Relay) -> ConnectorReply {
        .hello(app: AppInfo.versionLabel, definitions: ConnectorDefinitions.current.hash, sees: ClaudeAccountWords.sees(settings.rule))
    }

    /// One socket from its first word to its end.
    private func talk(to relay: Relay) async -> (welcomed: Bool, problem: StreamInboxProblem) {
        let socket = makeSocket(ConnectorAPI.socket(device: relay.device, platform: StreamInbox.platformName, link: relay.link))
        self.socket = socket
        isWelcome = false
        isDozing = false
        session.reopened()
        heardAt = clock()
        socket.open()
        let watching = Task { await watch(socket) }
        defer {
            watching.cancel()
            socket.close()
            if self.socket === socket {
                self.socket = nil
                isWelcome = false
            }
        }
        var welcomed = false
        do {
            try await socket.send(hello(relay).text)
            while self.socket === socket {
                let text = try await socket.receive()
                guard self.socket === socket else { break }
                heardAt = clock()
                heard += 1
                for step in session.hear(ConnectorMessage(text), now: heardAt) {
                    switch step {
                    case .send(let reply):
                        try await socket.send(reply.text)
                    case .welcomed:
                        welcomed = true
                        isWelcome = true
                        state = .ready
                        problem = nil
                        copySoon()
                    case .run(let call):
                        let reply = answer(call)
                        session.answered(call, with: reply, now: clock())
                        try await socket.send(reply.text)
                    }
                    askedAt = clock()
                }
            }
            return (welcomed, .unreachable)
        } catch {
            return (welcomed, StreamInboxProblem(error))
        }
    }

    /// Does one call. The switches are read for each, so turning Claude integration off takes effect at once.
    private func answer(_ call: ConnectorCall) -> ConnectorReply {
        guard isOn else { return .result(id: call.id, text: ClaudeWire.accessOffMessage, isError: true) }
        let result = perform(call)
        lastCallAt = clock()
        if !call.readOnly { owesICloud = true }
        let text = result.text.count <= ConnectorAPI.maxAnswer ? result.text : ClaudeAccountWords.tooLong
        return .result(id: call.id, text: text, isError: result.isError || text != result.text)
    }

    /// A socket that never says its first word is given up; one that has been silent is asked whether it lives.
    private func watch(_ socket: ConnectorSocket) async {
        await sleep(Self.answersWithin)
        guard !Task.isCancelled, self.socket === socket else { return }
        guard isWelcome else { return socket.close() }
        while !Task.isCancelled {
            await sleep(Self.pingAfter)
            guard !Task.isCancelled, self.socket === socket else { return }
            await rise(socket)
            if clock().timeIntervalSince(heardAt) < Self.pingAfter.inSeconds / 2 { continue }
            await check(socket)
        }
    }

    private func check(_ socket: ConnectorSocket) async {
        let before = heard
        try? await socket.send(ConnectorAPI.ping)
        await sleep(Self.answersWithin)
        // Closed, its `receive` ends, and `keepOpen` opens the next.
        if self.socket === socket, heard == before { socket.close() }
    }

    // MARK: The iPhone's life

    /// The app came in front, or left. Leaving, the relay is told, so it never offers a call to an app about to be suspended.
    func sceneChanged(inFront: Bool) {
        guard !standsInTheBackground, inFront != isInFront else { return }
        isInFront = inFront
        if inFront { return hurry() }
        guard !isWoken else { return }
        let time = BackgroundTime(holds: true, name: "Claude account")
        Task {
            await sendCopy()
            // Back in front meanwhile, it stays.
            if !isInFront, !isWoken { close() }
            time.end()
        }
    }

    /// The relay's push: Claude asked something and no device was there. In the background this device answers for a few
    /// seconds, waits a little for the next question, gives iCloud a moment for what was changed, and leaves.
    func handleWakePush() async {
        guard isOn, relay() != nil else { return }
        guard !standsInTheBackground, !isInFront else { return hurry() }
        // A second push while it answers: the first one's time holds.
        guard !isWoken else { return hurry() }
        let time = BackgroundTime(holds: true, name: "Claude account")
        defer { time.end() }
        isWoken = true
        askedAt = clock()
        hurry()
        let since = clock()
        while !isInFront, clock().timeIntervalSince(since) < Self.servesAtMost,
              session.waitsForWord || clock().timeIntervalSince(askedAt) < Self.lingers {
            await sleep(.milliseconds(250))
        }
        isWoken = false
        guard !isInFront else { return }
        close()
        if owesICloud {
            owesICloud = false
            await reachICloud()
        }
    }

    /// Whether a push is one for this: the ring's own wake-up with a word more, so an older HITList takes it for the ring's.
    nonisolated static func isWakePush(_ userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo["hitlist"] as? [AnyHashable: Any])?["claude"] != nil
    }

    static func handleWakePush(_ userInfo: [AnyHashable: Any]) async {
        guard isWakePush(userInfo) else { return }
        await shared?.handleWakePush()
    }

    /// As the ring's captures get it: a sync now on HITList's own engine, or a few seconds for the mirror's export.
    private static func letItReachICloud() async {
        #if os(iOS)
        if let engine = SyncEngine.shared, engine.isStarted {
            _ = await engine.syncWithin(.seconds(8), reason: "what Claude changed")
        } else {
            try? await Task.sleep(for: .seconds(5))
        }
        #endif
    }

    // MARK: The copy

    func tasksChanged() {
        guard isWelcome, settings.keepsAccountCopy else { return }
        copySoon()
    }

    /// Once the changes have been quiet for a little: one save after another sends one copy.
    private func copySoon() {
        copying?.cancel()
        let sleep = sleep
        copying = Task { [weak self] in
            await sleep(Self.copyAfter)
            guard !Task.isCancelled else { return }
            await self?.sendCopy()
        }
    }

    /// Gives the relay the open tasks Claude may see, if the person asked for that and they changed; takes the copy away if
    /// they no longer do.
    private func sendCopy() async {
        guard let socket, isWelcome else { return }
        let text = settings.keepsAccountCopy ? copyText() : nil
        // Said once a launch when there is none to keep, so one left from before the switch went off goes too.
        let mark = text.map { $0.hashValue } ?? 0
        guard mark != sentCopy else { return }
        do {
            try await socket.send(ConnectorReply.copy(asOf: clock(), text: text).text)
            sentCopy = mark
        } catch {}
    }

    // MARK: What Settings asks

    func refreshStatus() async {
        guard let relay = relay() else { return status = nil }
        do {
            let fresh = try await client.connectorStatus(link: relay.link)
            // The address is what a person pastes into Claude: only ever this relay's own.
            guard fresh.isAddress(of: relay.link) else { throw StreamInboxProblem.unreadable }
            status = fresh
            problem = nil
            if let code, code.expiresAt <= clock() { self.code = nil }
        } catch {
            problem = StreamInboxProblem(error)
        }
    }

    /// A new code for the page Claude opens.
    func makeCode() async {
        guard let relay = relay() else { return problem = .notALink }
        do {
            code = try await client.connectorCode(link: relay.link)
            problem = nil
        } catch {
            problem = StreamInboxProblem(error)
        }
    }

    func forgetCode() { code = nil }

    /// Signs every app out, on the relay, for all devices.
    func disconnectApps() async {
        guard let relay = relay() else { return }
        do {
            try await client.connectorDisconnect(link: relay.link)
            code = nil
            sentCopy = nil
            problem = nil
            await refreshStatus()
        } catch {
            problem = StreamInboxProblem(error)
        }
    }

    var thisDevice: String? { relay()?.device }
}

private extension Duration {
    var inSeconds: TimeInterval { TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18 }
}

// MARK: - The switches kept

extension ClaudeSettings {
    private func accountKey(_ base: String) -> String { base + (storeSuffix.map { ".\($0)" } ?? "") }

    /// "Connect your Claude account" on this device: off until switched on.
    var isAccountOn: Bool {
        get { defaults.bool(forKey: accountKey("claude.account")) }
        nonmutating set { defaults.set(newValue, forKey: accountKey("claude.account")) }
    }

    /// "Answer while my devices sleep": the relay keeps a copy of the open tasks Claude may see. Off until switched on.
    var keepsAccountCopy: Bool {
        get { defaults.bool(forKey: accountKey("claude.account.copy")) }
        nonmutating set { defaults.set(newValue, forKey: accountKey("claude.account.copy")) }
    }
}

// MARK: - The socket

/// A socket to the relay: URLSession's in the app, a pretend one in the tests.
@MainActor
protocol ConnectorSocket: AnyObject {
    func open()
    func send(_ text: String) async throws
    /// The next message; throws when the socket is closed or never opened.
    func receive() async throws -> String
    func close()
}

@MainActor
final class RelaySocket: ConnectorSocket {
    /// No redirect is followed (the key rides in the header), and none of the requests' own time limits: a socket is quiet
    /// for hours. `ClaudeAccountConnector.watch` says when one is dead.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 86_400
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: RefusesRedirects(), delegateQueue: nil)
    }()

    private let task: URLSessionWebSocketTask

    init(_ request: URLRequest) {
        var request = request
        request.timeoutInterval = 86_400
        task = Self.session.webSocketTask(with: request)
        task.maximumMessageSize = 2 * 1024 * 1024
    }

    func open() { task.resume() }

    func send(_ text: String) async throws {
        do { try await task.send(.string(text)) } catch { throw problem(error) }
    }

    func receive() async throws -> String {
        do {
            switch try await task.receive() {
            case .string(let text): return text
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: return ""
            }
        } catch {
            throw problem(error)
        }
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }

    /// A relay that answered the opening with something else than a socket says why in its status; one that closed a socket,
    /// in its code (`CLOSED` in connector.js).
    private func problem(_ error: Error) -> StreamInboxProblem {
        if let problem = Self.problem(closeCode: task.closeCode.rawValue) { return problem }
        guard let status = (task.response as? HTTPURLResponse)?.statusCode, status != 101 else { return StreamInboxProblem(error) }
        return [404, 405, 426].contains(status) ? .relayTooOld : StreamInboxProblem(status: status)
    }

    nonisolated static func problem(closeCode: Int) -> StreamInboxProblem? {
        switch closeCode {
        case 4001: .openTwice
        case 4002: .relayTooOld
        case 4003: .keyRefused
        default: nil
        }
    }
}
