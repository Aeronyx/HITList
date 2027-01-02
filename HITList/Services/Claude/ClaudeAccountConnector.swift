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
    /// What went wrong when the relay was asked how it stands, which the open page tries again by itself.
    private(set) var problem: StreamInboxProblem?
    /// What the person asked for and didn't get. Nothing tries that again, so it is said where they asked.
    private(set) var failure: Failure?

    struct Failure: Equatable {
        enum Asked { case code, disconnect }
        var asked: Asked
        var problem: StreamInboxProblem
    }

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
    /// The last one on its way out (`close`): `hasSpoken` once it has said all there was to say.
    @ObservationIgnored private var leaving: (socket: ConnectorSocket, hasSpoken: Bool)?
    /// Whoever holds the iPhone app awake until that one is gone.
    @ObservationIgnored private var whenLeft: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var isInFront = false
    @ObservationIgnored private var isWoken = false
    @ObservationIgnored private var isWelcome = false
    @ObservationIgnored private var heardAt = Date.distantPast
    /// How many messages came: whether one came since, whatever the clock says.
    @ObservationIgnored private var heard = 0
    /// The socket's pings and their answers, which come in the same order: whether what was said before one of them has arrived.
    @ObservationIgnored private var pings = 0
    @ObservationIgnored private var pongs = 0
    @ObservationIgnored private var askedAt = Date.distantPast
    /// The Mac said it is going to sleep (`bye`), and hasn't said `hello` since.
    @ObservationIgnored private var isDozing = false
    /// A change was made since iCloud last had a moment of its own (the iPhone in the background).
    @ObservationIgnored private var owesICloud = false
    /// Something changed since the copy was made, or nobody knows whether it arrived.
    @ObservationIgnored private var copyIsOld = true
    /// What was said of the copy last, while the relay may not have heard it.
    @ObservationIgnored private var saidOfCopy: SaidOfCopy?
    @ObservationIgnored private var sayings = 0
    @ObservationIgnored private var copying: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var online: Bool?
    @ObservationIgnored private var logged: (problem: StreamInboxProblem, at: Date)?
    /// The app has had its first seconds (`install`); a test's connector is made settled.
    @ObservationIgnored private var isSettled = true

    /// A socket the relay says nothing on for this long is asked whether it is alive, which also keeps it open on the way:
    /// Cloudflare closes one that is silent for long, and does not say how long that is.
    static let pingAfter: Duration = .seconds(30)
    /// How long the answer to that, or the first word of a new socket, may take.
    static let answersWithin: Duration = .seconds(12)
    /// The pauses before the socket is opened again, one after another; the last repeats.
    static let pauses: [Duration] = [.seconds(1), .seconds(3), .seconds(10), .seconds(30), .seconds(120), .seconds(300)]
    /// A socket that stood this long had worked, and the pauses begin again. One the relay closes sooner, time after time, had not.
    static let steadyAfter: Duration = .seconds(60)
    /// How long a socket's farewell may take: what it had taken is done, and what is said last arrives, or it is closed all the same.
    static let leavesWithin: Duration = .seconds(5)
    /// Woken in the background, all of it is over by then, iCloud's part and the farewell too, whatever is asked and however slow the
    /// relay or iCloud is: iOS gives a push thirty seconds, a launch that comes first among them, and then ends the app.
    static let wokenAtMost: TimeInterval = 23
    /// How long this device answers of these: once something was changed, iCloud needs some of them (`letItReachICloud`).
    static let servesAtMost: TimeInterval = 18
    static let servesAfterAChange: TimeInterval = 14
    /// How long it waits for the next question.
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
        connector.hearChanges(of: container)
        connector.install()
    }

    /// The person's own changes, and those another device made, which on the mirror are no save of this app's. The tips' store and the
    /// sync engine's books post their saves too: a copy made for each of those took its time of the main thread for nothing.
    func hearChanges(of container: ModelContainer) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self, weak container] note in
            let saved = (note.object as? ModelContext)?.container
            MainActor.assumeIsolated { if let saved, saved === container { self?.tasksChanged() } }
        })
        observers.append(center.addObserver(forName: .cloudKitImportSucceeded, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tasksChanged() }
        })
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
        watchNetwork()
        // Not while the app is being made: the relay's key is in the Keychain (`StreamInbox.link`), which nobody reads before
        // the first frame. An iPhone's scene comes in front meanwhile, or its push has asked already.
        Task { [weak self] in
            try? await Task.sleep(for: StreamInbox.launchDelay)
            self?.isSettled = true
            self?.refresh()
            ClaudeDeletedTasks.live.clearOld()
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
        copyIsOld = true
        Task {
            await sendCopy()
            await refreshStatus()
        }
    }

    /// Opens or closes the socket to match the switches, the relay and the app: after any of them changed.
    func refresh() {
        // Switched off with a copy still out there, a socket that is only being opened goes on: it takes that back.
        if wanted == nil || (!isOn && isWelcome) { close() }
        guard wanted != nil else { return }
        nap?.cancel()
        if !isOn { state = .off } else if socket == nil { state = .connecting }
        if running == nil { running = Task { [weak self] in await self?.keepOpen() } }
    }

    /// The relay to talk to now, if any. Switched off there is none, but for a copy of the tasks this device left there: that is taken
    /// back, however long the relay couldn't be reached.
    private var wanted: Relay? {
        guard isOn || settings.copyOut != nil, isSettled || isWoken, standsInTheBackground || isInFront || isWoken else { return nil }
        return relay()
    }

    /// The state with no socket.
    private var restingState: State {
        guard isOn else { return .off }
        guard isSettled || isWoken else { return .connecting }
        guard relay() != nil else { return .noRelay }
        return .asleep
    }

    /// What Claude sees on this device was chosen anew: the copy made under the old choice goes at once, the relay hears the new one,
    /// and the next copy is made once that has stood for a while. (A label's name is typed: "privat" hides nothing.)
    func ruleChanged() {
        copyIsOld = true
        guard let socket, isWelcome else { return }
        Task {
            await takeCopyBack(over: socket)
            try? await socket.send(hello().text)
        }
        copySoon()
    }

    // MARK: The socket

    /// Nothing is canceled: the socket says its farewell and closes, `talk` ends with it, and `keepOpen` finds that no relay is wanted
    /// (or, switched on again meanwhile, opens the next). What was taken is still done first. It has `leavesWithin` for all of it: over a
    /// line that is dead or full nothing goes out, and nothing says so.
    private func close() {
        nap?.cancel()
        state = restingState
        guard let socket else { return }
        self.socket = nil
        // Not open yet, or no word from the relay: nobody is there to say goodbye to.
        guard isWelcome else { return socket.close() }
        isWelcome = false
        leaving = (socket, false)
        let isForGood = !isOn || relay() == nil
        Task {
            if isForGood {
                await takeCopyBack(over: socket)
                // And the other devices' pages stop naming what this one lets Claude see.
                try? await socket.send(hello(sees: "").text)
            }
            try? await socket.send(ConnectorReply.bye.text)
            guard leaving?.socket === socket else { return }
            leaving?.hasSpoken = true
            if !isInUse(socket) { socket.close() }
        }
        Task {
            await sleep(Self.leavesWithin)
            socket.close()
        }
    }

    /// Whether `talk` listens on: the socket is this device's, or on its way out with something still to hear.
    private func isInUse(_ socket: ConnectorSocket) -> Bool {
        if self.socket === socket { return true }
        guard let leaving, leaving.socket === socket else { return false }
        return !leaving.hasSpoken || session.waitsForWord || saidOfCopy != nil
    }

    /// Something says it may work now, or may have died unnoticed: an app that came forward, a Mac that woke, the network's
    /// return, a wake-up. A pause ends; a socket that stands is asked whether it is alive.
    func hurry() {
        refresh()
        guard let socket, isWelcome else { return }
        Task {
            await rise(socket)
            await check(socket)
        }
    }

    /// The Mac goes to sleep: the relay asks another device meanwhile, rather than wait for this one first, and has the copy of now.
    /// The socket is left as it is; it may outlive a short sleep.
    func doze() {
        guard let socket, isWelcome, !isDozing else { return }
        isDozing = true
        Task {
            try? await socket.send(ConnectorReply.bye.text)
            if copying != nil { await sendCopy() }
        }
    }

    /// Awake again: whatever runs says so.
    private func rise(_ socket: ConnectorSocket) async {
        guard isDozing else { return }
        isDozing = false
        try? await socket.send(hello().text)
    }

    private func keepOpen() async {
        var failures = 0
        while let relay = wanted {
            let openedAt = clock()
            let ended = await talk(to: relay)
            guard wanted != nil else { break }
            // Left and wanted again meanwhile (off and on, the app back in front): nothing had failed.
            if ended.wasLeft, isOn {
                failures = 0
                continue
            }
            // Another HITList on this device has the socket now: at once, the two would take it from each other for ever.
            let isTaken = ended.problem == .openTwice
            if ended.welcomed, !isTaken, clock().timeIntervalSince(openedAt) >= Self.steadyAfter.inSeconds { failures = 0 }
            // One that had worked and closed is opened again without a word; what fails to open, or never stays open, says why.
            let isQuiet = ended.welcomed && !isTaken && failures < 2
            if isOn { state = isQuiet ? .connecting : .trouble(ended.problem) }
            if !isQuiet, !isTaken { note(ended.problem) }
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

    /// For the sync log: one kind of trouble once an hour, however often it is tried.
    private func note(_ problem: StreamInboxProblem) {
        if let logged, logged.problem == problem, clock().timeIntervalSince(logged.at) < 3_600 { return }
        logged = (problem, clock())
        log("Claude account: the relay wasn't reached (\(problem))", .notice)
    }

    private func hello(sees: String? = nil) -> ConnectorReply {
        .hello(app: AppInfo.versionLabel, definitions: ConnectorDefinitions.current.hash, sees: sees ?? ClaudeAccountWords.sees(settings.rule))
    }

    /// How one socket ended: whether the relay had welcomed it, whether this device had left it (`close`), and else why.
    private struct Ended {
        var welcomed: Bool
        var wasLeft: Bool
        var problem: StreamInboxProblem
    }

    /// One socket from its first word to its end.
    private func talk(to relay: Relay) async -> Ended {
        let socket = makeSocket(ConnectorAPI.socket(device: relay.device, platform: StreamInbox.platformName, link: relay.link))
        self.socket = socket
        isWelcome = false
        isDozing = false
        pings = 0
        pongs = 0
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
            if leaving?.socket === socket {
                leaving = nil
                let waiting = whenLeft
                whenLeft = []
                waiting.forEach { $0.resume() }
            }
            // Said over a line that may have been dead already: again over the next.
            if saidOfCopy != nil {
                saidOfCopy = nil
                copyIsOld = true
            }
        }
        var welcomed = false
        var problem = StreamInboxProblem.unreachable
        do {
            try await socket.send(hello().text)
            while isInUse(socket) {
                let text = try await socket.receive()
                heardAt = clock()
                heard += 1
                let message = ConnectorMessage(text)
                if message == .pong { heardPong() }
                guard isInUse(socket) else { break }
                // On its way out nothing new is taken.
                if self.socket !== socket, case .offer = message { continue }
                for step in session.hear(message, now: heardAt) {
                    switch step {
                    case .send(let reply):
                        try await socket.send(reply.text)
                    case .welcomed:
                        guard self.socket === socket else { break }
                        welcomed = true
                        isWelcome = true
                        SyncEngine.shared?.networkLives(.answer) // round 45: the relay answers, so iCloud may be asked again
                        await isThere(over: socket)
                    case .run(let call):
                        let reply = answer(call)
                        session.answered(call, with: reply, now: clock())
                        try await socket.send(reply.text)
                    }
                    askedAt = clock()
                }
            }
        } catch {
            problem = StreamInboxProblem(error)
        }
        return Ended(welcomed: welcomed, wasLeft: self.socket !== socket, problem: problem)
    }

    /// The relay hears this device. Switched off, it came only to take its copy back.
    private func isThere(over socket: ConnectorSocket) async {
        guard isOn else { return close() }
        state = .ready
        problem = nil
        // A copy nobody wants any more, or made under another choice, goes before anything else is said.
        if let kept = settings.copyOut, !settings.keepsAccountCopy || kept != ClaudeAccountWords.sees(settings.rule) { await takeCopyBack(over: socket) }
        copySoon()
    }

    /// Does one call. The switches are read for each, so turning Claude integration off takes effect at once.
    private func answer(_ call: ConnectorCall) -> ConnectorReply {
        guard isOn else { return .result(id: call.id, text: ClaudeWire.accessOffMessage, isError: true) }
        let result = perform(call)
        lastCallAt = clock()
        if !call.readOnly { owesICloud = true }
        guard result.text.utf16.count > ConnectorAPI.maxAnswer else { return .result(id: call.id, text: result.text, isError: result.isError) }
        // A change is done by now, whatever its answer's length: told to ask for less, Claude would have it done again.
        let isDone = !call.readOnly && !result.isError
        return .result(id: call.id, text: isDone ? ClaudeAccountWords.doneTooLong : ClaudeAccountWords.tooLong, isError: !isDone)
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
        guard self.socket === socket else { return }
        let before = heard
        pings += 1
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
        guard socket != nil else { return close() }
        let time = BackgroundTime(holds: true, name: "Claude account")
        Task {
            await sendCopy()
            await leave()
            time.end()
        }
    }

    /// Says goodbye, unless the app is in front or awake again meanwhile, and waits until that is out: iOS suspends the app as soon as
    /// nobody holds it.
    private func leave() async {
        if !isInFront, !isWoken { close() }
        guard leaving != nil else { return }
        await withCheckedContinuation { whenLeft.append($0) }
    }

    /// The relay's push: Claude asked something and no device was there. In the background this device answers for a few
    /// seconds, waits a little for the next question, gives iCloud a moment for what was changed, and leaves.
    ///
    /// `came`: when the push did, if something else was asked first.
    func handleWakePush(came: Date? = nil) async {
        guard isOn, relay() != nil else { return }
        guard !standsInTheBackground, !isInFront else { return hurry() }
        askedAt = clock()
        // A second push while it answers: the first one's time holds, and what this one came for is waited for a little too.
        guard !isWoken else { return hurry() }
        let time = BackgroundTime(holds: true, name: "Claude account")
        defer { time.end() }
        let since = came ?? clock()
        isWoken = true
        owesICloud = false
        hurry()
        // Until it is there, too: where the signal is weak that alone may take longer than the next question is waited for.
        while !isInFront, clock().timeIntervalSince(since) < (owesICloud ? Self.servesAfterAChange : Self.servesAtMost),
              !isWelcome || session.waitsForWord || clock().timeIntervalSince(askedAt) < Self.lingers {
            await sleep(.milliseconds(250))
        }
        isWoken = false
        guard !isInFront else { return }
        let left = Self.wokenAtMost - clock().timeIntervalSince(since)
        let hasChanged = owesICloud, standing = socket
        owesICloud = false
        await within(left) { [self] in
            let iCloud = hasChanged ? Task { await reachICloud() } : nil
            // What Claude changed here is in the copy too, before nobody is there again: as far as there is time to make one.
            if hasChanged, left >= Self.leavesWithin.inSeconds { await sendCopy(hasReader: true) }
            await leave()
            await iCloud?.value
        }
        // Over a dead or a full line it was not out in time; the app must not be suspended with it.
        if !isInFront, !isWoken { standing?.close() }
    }

    /// Until `work` is over or the time is: it goes on then as far as it can, and nobody waits for it.
    private func within(_ seconds: TimeInterval, _ work: @escaping @MainActor () async -> Void) async {
        let sleep = sleep
        await withCheckedContinuation { (over: CheckedContinuation<Void, Never>) in
            var isOver = false
            let end = { @MainActor in
                guard !isOver else { return }
                isOver = true
                over.resume()
            }
            let limit = Task { await sleep(.seconds(seconds)); end() }
            Task { await work(); limit.cancel(); end() }
        }
    }

    /// Whether a push is one for this: the ring's own wake-up with a word more, so an older HITList takes it for the ring's.
    nonisolated static func isWakePush(_ userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo["hitlist"] as? [AnyHashable: Any])?["claude"] != nil
    }

    static func handleWakePush(_ userInfo: [AnyHashable: Any]) async {
        await shared?.handlePush(isOurs: isWakePush(userInfo))
    }

    /// The relay's push, for Claude (`isOurs`) or the ring. Of several for an iPhone that was away Apple keeps the last alone, so behind the
    /// ring's may have been one of Claude's: a change that waits is made now, not when the app is opened next.
    func handlePush(isOurs: Bool) async {
        if isOurs { return await handleWakePush() }
        guard isOn, !standsInTheBackground, !isInFront, !isWoken, let relay = relay() else { return }
        let came = clock()
        guard let status = try? await client.connectorStatus(link: relay.link), status.waiting > 0 else { return }
        await handleWakePush(came: came)
    }

    /// As the ring's captures get it: a sync now on HITList's own engine, or a few seconds for the mirror's export.
    private static func letItReachICloud() async {
        #if os(iOS)
        if let engine = SyncEngine.shared {
            await engine.syncWithin(8, reason: "what Claude changed")
        } else {
            try? await Task.sleep(for: .seconds(5))
        }
        #endif
    }

    // MARK: The copy

    func tasksChanged() {
        copyIsOld = true
        copySoon()
    }

    /// Once the changes have been quiet for a little: one save after another sends one copy.
    private func copySoon() {
        guard isWelcome, copyIsOld, settings.keepsAccountCopy else { return }
        copying?.cancel()
        let sleep = sleep
        copying = Task { [weak self] in
            await sleep(Self.copyAfter)
            guard !Task.isCancelled, let self else { return }
            copying = nil
            await sendCopy()
        }
    }

    /// Gives the relay the open tasks Claude may see, if the person asked for that and something changed; takes this device's copy
    /// back if they no longer do. Of a copy another device left nothing is said.
    ///
    /// `hasReader`: an app has just asked something. Otherwise the relay is asked first: with no app signed in nobody could read a copy,
    /// and Disconnect, on whichever device, said that it is gone.
    private func sendCopy(hasReader: Bool = false) async {
        guard let socket, isWelcome, isOn else { return }
        guard settings.keepsAccountCopy else { return await takeCopyBack(over: socket) }
        guard copyIsOld else { return }
        if !hasReader {
            guard let relay = relay(), let status = try? await client.connectorStatus(link: relay.link), !status.apps.isEmpty else { return }
            guard self.socket === socket, isWelcome, isOn, settings.keepsAccountCopy, copyIsOld else { return }
        }
        copying?.cancel()
        copying = nil
        copyIsOld = false
        guard let text = TapWatch.shared.piece("Claude", copyText) else { return await takeCopyBack(over: socket) }
        // Written down before it goes: whatever happens next, it is known that there is one to take back.
        settings.copyOut = ClaudeAccountWords.sees(settings.rule)
        await sayOfCopy(text, over: socket)
    }

    private func takeCopyBack(over socket: ConnectorSocket) async {
        guard settings.copyOut != nil else { return }
        await sayOfCopy(nil, over: socket)
    }

    /// A copy, or that there is none (`isThere`), and the ping that went after it.
    private struct SaidOfCopy {
        var number: Int
        var isThere: Bool
        var ping: Int?
    }

    /// The relay answers no `copy`, but a ping, and in order: once that is answered the copy has arrived, and until then nobody knows.
    private func sayOfCopy(_ text: String?, over socket: ConnectorSocket) async {
        guard isInUse(socket) else { return }
        sayings += 1
        let number = sayings
        saidOfCopy = SaidOfCopy(number: number, isThere: text != nil)
        do {
            try await socket.send(ConnectorReply.copy(asOf: clock(), text: text).text)
            // Something later was said of it, or the socket ended.
            guard saidOfCopy?.number == number else { return }
            pings += 1
            saidOfCopy?.ping = pings
            try await socket.send(ConnectorAPI.ping)
        } catch {}
    }

    private func heardPong() {
        pongs += 1
        guard let said = saidOfCopy, let ping = said.ping, pongs >= ping else { return }
        saidOfCopy = nil
        if !said.isThere { settings.copyOut = nil }
    }

    // MARK: What Settings asks

    /// The relay's word while the page is open. An app signs in with the code the page shows, so while there is one the relay is asked
    /// every few seconds, for the ten minutes it is good; else now and then, and only while somebody may be looking. (Each time keeps the
    /// relay's object in memory for ten seconds, and what that may cost in a day has an end: a page left open on its steps, asking every
    /// four seconds for ever, took five sixths of it, and the ring's captures go by the same.)
    func follow(isLookedAt: Bool) async {
        await refreshStatus()
        while !Task.isCancelled, code != nil || isLookedAt {
            await sleep(code != nil ? Self.asksWithACode : Self.asksWithout)
            guard !Task.isCancelled else { return }
            await refreshStatus()
        }
    }

    static let asksWithACode: Duration = .seconds(4)
    static let asksWithout: Duration = .seconds(30)

    func refreshStatus() async {
        if let code, code.expiresAt <= clock() { self.code = nil }
        guard let relay = relay() else { return status = nil }
        do {
            let fresh = try await client.connectorStatus(link: relay.link)
            // The address is what a person pastes into Claude: only ever this relay's own.
            guard fresh.isAddress(of: relay.link) else { throw StreamInboxProblem.unreadable }
            status = fresh
            problem = nil
            // It answers: a socket that waits for its next try needn't, but for one another HITList has.
            if state != .trouble(.openTwice) { nap?.cancel() }
            // Kept, and not there: an app has signed in since, or another device took it away.
            if fresh.copy == nil, !fresh.apps.isEmpty, saidOfCopy == nil, copying == nil {
                copyIsOld = true
                copySoon()
            }
        } catch {
            problem = StreamInboxProblem(error)
        }
    }

    /// A new code for the page Claude opens.
    func makeCode() async {
        failure = nil
        guard let relay = relay() else { return failure = Failure(asked: .code, problem: .notALink) }
        do {
            code = try await client.connectorCode(link: relay.link)
        } catch {
            failure = Failure(asked: .code, problem: StreamInboxProblem(error))
        }
    }

    /// The page is left, or an app has signed in with it.
    func forgetCode() {
        code = nil
        failure = nil
    }

    /// Signs every app out, on the relay, for all devices.
    func disconnectApps() async {
        failure = nil
        guard let relay = relay() else { return failure = Failure(asked: .disconnect, problem: .notALink) }
        do {
            try await client.connectorDisconnect(link: relay.link)
            code = nil
            // The relay's own word: the copy is gone, whoever left it.
            settings.copyOut = nil
            saidOfCopy = nil
            copyIsOld = true
            await refreshStatus()
        } catch {
            failure = Failure(asked: .disconnect, problem: StreamInboxProblem(error))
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

    /// This device left a copy with the relay, made under this choice (`ClaudeAccountWords.sees`), and the relay hasn't heard yet that it is
    /// taken back. Kept through a restart: a copy goes when the person says so, however long the relay can't be told.
    var copyOut: String? {
        get { defaults.string(forKey: accountKey("claude.account.copyOut")) }
        nonmutating set { defaults.set(newValue, forKey: accountKey("claude.account.copyOut")) }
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
        // A page or a way elsewhere, where a socket was asked for, is not the relay's: a Wi-Fi network's sign-in, say.
        if (200..<400).contains(status) { return .unreachable }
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
