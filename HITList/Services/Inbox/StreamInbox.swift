import Foundation
import OSLog
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Tasks said to the Stream ring, taken from the relay of George's own (brief 176; `relay/stream-inbox`).
///
/// The ring's audio goes only to the Stream app; Stream's captures reach the relay (its webhook, or the relay asking
/// Stream every minute) and wait there. `check` claims what waits (the relay holds it for this device an hour, and wakes
/// it again at 10 and 40 minutes while it is unacked),
/// makes each capture this device hasn't added before into a task by Siri's road (`SpokenTask`, then
/// `IntentActions.addTask`: the quick-add parser, its dates, priority and #Group, and the same save, so reminders,
/// widgets and iCloud follow as for any task), and acks every id it handled: added, or left in Stream by the "starts
/// with Task" rule. A capture whose save failed is not acked, so the relay offers it again. One check at a time, 15 s a
/// request, no retry loops: what didn't go through waits for the next one.
///
/// It asks, only while connected, when something happens: a few seconds after launch (never in `App.init`), when the
/// app comes forward (the iPhone's scene, the Mac's `NSApplication.didBecomeActive`) or the Mac wakes from sleep, on
/// the relay's wake-up, in the iPhone's background refresh (after `WidgetRefresh.run`) and whenever the app is woken in
/// the background (`WidgetRefresh.settle`: a push, the refresh, the Mac's hourly activity), when the network comes
/// back, on Connect, Check now and a test capture, and at once when the system gives a new push token. No clock ticks
/// while the relay says this device's wake-ups work (round 37, brief 179: `InboxPushState.wakeUpsWork`); until it
/// does, each check that ends arms one look a minute on (`armLook`), which stops the moment a claim says they work. A
/// check that adds a task while the iPhone app is in the background holds the app awake a little longer, so the task
/// is sent to iCloud before it is suspended.
@MainActor
@Observable
final class StreamInbox {
    private(set) static var shared: StreamInbox?

    /// Why a check runs; the automatic ones skip when another began moments ago.
    enum Reason: String {
        case launch = "launch"
        case cameForward = "the app came forward"
        /// The armed look: a minute on while wake-ups aren't known to work, and after a check that got no answer.
        case everyMinute = "the next look"
        case woken = "a wake in the background"
        case backgroundRefresh = "the background refresh"
        case checkNow = "Check now"
        case connected = "connecting"
        case test = "a test capture"
        /// The relay's background push: a capture just arrived.
        case wakePush = "a wake-up from the relay"
        /// The Mac woke from sleep (a wake-up it slept through may come late, or not at all).
        case wokeFromSleep = "the Mac woke from sleep"
        case networkBack = "the network came back"
        /// The system gave a push token this device hadn't: the relay hears it now, so it never keeps a dead one.
        case newPushToken = "a new push token"

        var isAutomatic: Bool {
            switch self {
            case .cameForward, .everyMinute, .woken, .wokeFromSleep, .networkBack: true
            default: false
            }
        }

        /// Claims after any check already under way instead of joining it: that one claimed before the capture arrived,
        /// or with the old token.
        var comesAfterOneUnderWay: Bool { self == .wakePush || self == .newPushToken }

        /// The relay's status is asked too (Settings shows it) when the app is in front; otherwise at most every
        /// `statusEvery`, and never in the background, where the seconds belong to the capture.
        var asksStatus: Bool { [.checkNow, .connected, .test, .launch].contains(self) }
    }

    /// How a wake-up push's check went, for the push handler's completion.
    enum WakeResult: Equatable {
        case newData, noData, failed
    }

    /// What one check did.
    struct CheckResult: Equatable, Sendable {
        var added = 0
        /// Left in Stream by the rule, empty, or added on this device before.
        var skipped = 0
        /// Not saved: offered again next time.
        var failed = 0
        var problem: StreamInboxProblem?
        /// Not connected, or an automatic check that another had just covered.
        var ran = true

        static let didNotRun = CheckResult(ran: false)
    }

    /// The minute's look, while wake-ups aren't known to work.
    static let interval: TimeInterval = 60
    nonisolated static let launchDelay: Duration = .seconds(3)
    /// An automatic check this soon after one that got the relay's answer is left out.
    static let automaticGap: TimeInterval = 20
    /// The looks after checks that got no answer, one after another; the last repeats while it keeps failing.
    static let unansweredSpacing: [TimeInterval] = [60, 5 * 60, 15 * 60]
    static let statusEvery: TimeInterval = 30 * 60

    // What Settings shows.
    private(set) var isConnected: Bool
    private(set) var origin: String?
    private(set) var isChecking = false
    private(set) var lastCheckedAt: Date?
    private(set) var lastCaptureAt: Date?
    private(set) var addedToday = 0
    private(set) var problem: StreamInboxProblem?
    private(set) var relayStatus: InboxStatus?
    /// The relay's rule, as the last claim or status said it (a cache: the relay keeps it, for every device).
    private(set) var onlyStartingWithTask: Bool
    /// The words a capture may start with, as the relay last said them (a cache, like the rule). Not `wakeWords`, the
    /// status line's words on wake-up pushes.
    private(set) var chosenWakeWords: [WakeWord]
    /// Whether the relay can wake this device, as the last claim said.
    private(set) var wakeState: InboxPushState?
    /// The id the relay knows this device by, from the Keychain beside the key (`resolveDeviceID`): made once, kept
    /// through Disconnect and Connect, never in the settings a backup carries. Nil until it is first wanted (never read
    /// while the app is being made) or while the Keychain can't be read.
    private(set) var deviceID: String?

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let settings: StreamInboxSettings
    @ObservationIgnored private let keyStore: StreamInboxKeyStore
    @ObservationIgnored private let client: StreamInboxClient
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let storeIsReal: () -> Bool
    @ObservationIgnored private let isActive: @MainActor () -> Bool
    @ObservationIgnored private let pushEnvironment: @MainActor () -> InboxPushRegistration.Environment
    /// The iPhone's: an ack that failed goes again as a background upload iOS finishes after suspension (round 3,
    /// finding 4). None on the Mac and in the tests' inboxes (theirs records).
    @ObservationIgnored private let ackSender: StreamInboxAckSender?
    @ObservationIgnored private let addTask: @MainActor (String, Date, ModelContext) throws -> UUID
    @ObservationIgnored private let log: @MainActor (String, SyncLogEntry.Level) -> Void
    /// The app's own inbox: timers, observers, background time. Off for the hosted tests' inboxes.
    @ObservationIgnored private let isLive: Bool

    /// The inbox key, read from the Keychain once.
    @ObservationIgnored private var key: String?
    @ObservationIgnored private var running: Task<CheckResult, Never>?
    @ObservationIgnored private var statusAskedAt: Date?
    /// The one sleep to the next minute's look, while wake-ups aren't known to work; nil otherwise.
    @ObservationIgnored private var look: Task<Void, Never>?
    /// Each arming's number: a look that wakes after it was replaced does nothing.
    @ObservationIgnored private var lookArming = 0
    /// When the armed look is due (the tests read it): nil while nothing is armed.
    @ObservationIgnored private(set) var nextLookAt: Date?
    /// How the look sleeps: `Task.sleep` in the app, the tests' own clock in theirs; nil (the other tests) arms nothing.
    @ObservationIgnored private let sleep: (@MainActor (Duration) async -> Void)?
    /// The network as last heard (`networkChanged`).
    @ObservationIgnored private var online: Bool?
    /// The push token the system gave this process (review finding 4): one in the settings that isn't this is from
    /// before, perhaps another device's.
    @ObservationIgnored private var heardToken: String?
    /// Checks in a row that got no answer from the relay (`StreamInboxProblem.isNoAnswer`): something may be pending.
    @ObservationIgnored private var unanswered = 0
    /// When a check last got the relay's answer: the automatic checks' gap counts from it (review finding 2).
    @ObservationIgnored private var lastAnsweredAt: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var launchTask: Task<Void, Never>?
    @ObservationIgnored private var loggedProblem: StreamInboxProblem?

    private static let osLog = Logger(subsystem: "com.trammells.hitlist", category: "inbox")

    init(container: ModelContainer, defaults: UserDefaults = AppGroup.defaults,
         keyStore: StreamInboxKeyStore = KeychainInboxKey(), client: StreamInboxClient = .live(), isLive: Bool = false,
         clock: @escaping () -> Date = Date.init,
         storeIsReal: @escaping () -> Bool = { !ModelContainerFactory.isRunningInMemory },
         isActive: @escaping @MainActor () -> Bool = StreamInbox.appIsActive,
         pushEnvironment: @escaping @MainActor () -> InboxPushRegistration.Environment = StreamInbox.signedPushEnvironment,
         ackSender: StreamInboxAckSender? = nil,
         addTask: @escaping @MainActor (String, Date, ModelContext) throws -> UUID = StreamInbox.addThroughQuickAdd,
         sleep: (@MainActor (Duration) async -> Void)? = nil,
         log: @escaping @MainActor (String, SyncLogEntry.Level) -> Void = { line, level in
             CloudSyncMonitor.shared.write(.note, line, level: level)
         }) {
        let settings = StreamInboxSettings(defaults: defaults)
        self.container = container
        self.settings = settings
        self.keyStore = keyStore
        self.client = client
        self.isLive = isLive
        self.clock = clock
        self.storeIsReal = storeIsReal
        self.isActive = isActive
        self.pushEnvironment = pushEnvironment
        self.ackSender = ackSender
        self.addTask = addTask
        self.sleep = sleep ?? (isLive ? Self.sleepInTheApp : nil)
        self.log = log
        onlyStartingWithTask = settings.onlyStartingWithTask
        chosenWakeWords = settings.wakeWords
        lastCheckedAt = settings.lastCheckedAt
        lastCaptureAt = settings.lastCaptureAt
        addedToday = settings.addedToday(now: clock())
        // The address now; the Keychain only when the key is first wanted (`link`), never while the app's first frame
        // is being made (this runs in `App.init`).
        origin = settings.origin
        isConnected = settings.origin != nil
    }

    /// The look's sleep in the app: a few seconds' leeway, so the system may fold it into other work.
    static let sleepInTheApp: @MainActor (Duration) async -> Void = { duration in
        try? await Task.sleep(for: duration, tolerance: .seconds(10))
    }

    /// Siri's road: the quick-add parser and `TaskActions.create` on the app's main context, the words read as of `now`
    /// (when they were said).
    /// A capture that is all date, time or priority ("Task, December twentieth.", "Task, tomorrow at 4pm.") is never
    /// dropped: with nothing left for a title, the words as said are the title, and what was read from them still applies
    /// (brief 195, review round 1; before, the capture was counted skipped and acknowledged, and left Stream unsaved).
    static let addThroughQuickAdd: @MainActor (String, Date, ModelContext) throws -> UUID = { text, now, context in
        do {
            return try IntentActions.addTask(text, group: nil, in: context, now: now).id
        } catch IntentFailure.emptyTitle {
            var result = quickAddParser(now: now, in: context).parse(IntentActions.dictationNormalized(text))
            result.title = text
            return try TaskActions.create(from: result, defaultProject: nil, defaultLabel: nil, in: context).id
        }
    }

    /// The title quick add will give these words, for the note written before a save (`StreamInboxSettings.Adding`): the
    /// words as said where nothing else is left for one (`addThroughQuickAdd`).
    static func expectedTitle(_ text: String, now: Date, in context: ModelContext) -> String {
        let title = TaskLimits.clampedTitle(quickAddParser(now: now, in: context).parse(IntentActions.dictationNormalized(text)).title)
        return title.isEmpty ? TaskLimits.clampedTitle(text) : title
    }

    /// Quick add's parser as `IntentActions.addTask` makes it: this store's Groups and labels, the week's first day.
    static func quickAddParser(now: Date, in context: ModelContext) -> QuickAddParser {
        let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        let labels = (try? context.fetch(FetchDescriptor<TaskLabel>())) ?? []
        return QuickAddParser(now: now, knownProjects: projects.map(\.name), knownLabels: labels.map(\.name),
                              weekStart: Preferences.weekStartWeekday())
    }

    /// Whether the app is in front: the iPhone's state (a check in the background spends nothing on the status), and
    /// always on the Mac, whose app keeps running.
    static func appIsActive() -> Bool {
        #if os(iOS)
        UIApplication.shared.applicationState == .active
        #else
        true
        #endif
    }

    // MARK: - Starting (the app)

    /// From `HITListApp.init`: the observers now, the first check a few seconds later (its end arms the minute's look if
    /// wake-ups aren't known to work).
    static func start(container: ModelContainer) {
        guard shared == nil else { return }
        #if os(iOS)
        let ackSender: StreamInboxAckSender? = BackgroundAck.Sender()
        #else
        let ackSender: StreamInboxAckSender? = nil
        #endif
        #if DEBUG
        let inbox = StreamInboxDebug.inbox(container: container)
            ?? StreamInbox(container: container, isLive: true, ackSender: ackSender)
        #else
        let inbox = StreamInbox(container: container, isLive: true, ackSender: ackSender)
        #endif
        shared = inbox
        inbox.install()
    }

    private func install() {
        #if os(macOS)
        // A Mac app left for another keeps its scene "active" (round 35): the app's own activation is "came back".
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameForward() }
        })
        // A Mac that slept may have slept through a wake-up: Apple keeps the last push for a device that is away and
        // hands it over when it is back, and this asks as well, once the network has had a moment.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                           object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wokeFromSleep() }
        })
        #endif
        watchNetwork()
        #if DEBUG
        StreamInboxDebug.connectIfAsked(self)
        #endif
        guard isConnected else { return }
        launchTask = Task { [weak self] in
            try? await Task.sleep(for: Self.launchDelay)
            guard let self else { return }
            self.launchTask = nil
            await self.check(.launch)
        }
    }

    /// The iPhone's scene came forward (`HITListApp`), or the Mac app was activated.
    func cameForward() {
        guard isLive, isConnected, launchTask == nil else { return }
        Task { await check(.cameForward) }
    }

    /// A check that nothing waits on: a wake in the background (`WidgetRefresh.settle`), the relay's wake-up on the
    /// Mac, the network's return, a new push token. A wake-up's capture arrived after a check under way had claimed, so
    /// its own check comes after that one, never joined to it (round 3, finding 2); a new token's too.
    func checkSoon(_ reason: Reason) {
        guard isConnected else { return }
        Task {
            if reason.comesAfterOneUnderWay { _ = await running?.value }
            await check(reason)
        }
    }

    /// The Mac woke from sleep: a check once the network has had `delay` to come back (if it hasn't, its return asks).
    func wokeFromSleep(after delay: Duration = StreamInbox.launchDelay) {
        guard isConnected else { return }
        Task {
            try? await Task.sleep(for: delay)
            await check(.wokeFromSleep)
        }
    }

    /// The network as `CloudSyncMonitor` hears it (its own `NWPathMonitor`): gone and back again asks the relay. The
    /// first answer of a launch is not a return.
    func networkChanged(online now: Bool) {
        let cameBack = CloudSyncMonitor.networkCameBack(was: online, is: now)
        online = now
        if now == false { armLook() }
        if cameBack { checkSoon(.networkBack) }
    }

    /// Follows `CloudSyncMonitor.isOnline` without a monitor of its own: each change is heard once, then watched again.
    private func watchNetwork() {
        let monitor = CloudSyncMonitor.shared
        let now = withObservationTracking { monitor.isOnline } onChange: { [weak self] in
            Task { @MainActor in self?.watchNetwork() }
        }
        if let now { networkChanged(online: now) }
    }

    /// How long until the next look, or nil for none: while connected and the network isn't known to be gone, a minute
    /// while wake-ups aren't known to work, and after a check that got no answer a minute, five, then every fifteen
    /// (back to none, or the minute, at the first answer).
    private var lookAfter: TimeInterval? {
        guard isConnected, online != false else { return nil }
        if unanswered > 0 { return Self.unansweredSpacing[min(unanswered, Self.unansweredSpacing.count) - 1] }
        return wakeState?.wakeUpsWork == true ? nil : Self.interval
    }

    /// Arms the next look, or nothing: one sleep to a known deadline, armed again by each check that ends (round 37,
    /// brief 179). Each call replaces what was armed, so a look is always timed from the last check, never two at once.
    private func armLook() {
        look?.cancel()
        look = nil
        nextLookAt = nil
        lookArming += 1
        guard let sleep, let after = lookAfter else { return }
        let arming = lookArming
        nextLookAt = clock().addingTimeInterval(after)
        look = Task { [weak self] in
            await sleep(.seconds(after))
            guard !Task.isCancelled, let self, arming == self.lookArming else { return }
            self.look = nil
            self.nextLookAt = nil
            // A check that ends arms the next look; one that didn't run (another had just begun) leaves it to that one,
            // or arms it here if nothing else did.
            let result = await self.check(.everyMinute)
            if !result.ran, self.look == nil { self.armLook() }
        }
    }

    // MARK: - Connecting

    /// The link pasted in Settings: the relay is asked for its status with the key before anything is kept. Nil when
    /// connected; otherwise what went wrong. A first check follows (`checkAfter`; the tests run their own).
    func connect(linkText: String, checkAfter: Bool = true) async -> StreamInboxProblem? {
        guard let link = InboxLink(linkText) else { return .notALink }
        // Read before anything is asked: whether this device was connected already (a key on it) or connects fresh. A
        // Keychain that can't be read connects nothing: never an id made by accident.
        let hadKey: Bool
        if key != nil {
            hadKey = true
        } else {
            switch keyStore.read() {
            case .found: hadKey = true
            case .notFound: hadKey = false
            case .unavailable: return .keyUnavailable
            }
        }
        let status: InboxStatus
        do {
            status = try await client.status(link: link)
        } catch {
            return StreamInboxProblem(error)
        }
        // The id before the key (second review): a Connect that fails at the id leaves no key behind, so the next one is
        // as fresh as this one and never takes the id in restored settings for this device's own.
        if case .failure(let problem) = resolveDeviceID(keyOnDevice: hadKey) { return problem }
        do {
            try keyStore.save(link.key)
        } catch {
            return .keychain
        }
        key = link.key
        if !hadKey, settings.pushToken != heardToken {
            // Connected fresh (review finding 4): a token in these settings that this process didn't hear is another
            // device's, restored with them. The system gives this one its own.
            settings.pushToken = nil
        }
        // What this device handled and couldn't ack (`unackedIDs`) and what it added (`addedIDs`) stay: an ack is by
        // capture id, and the next check sends it first (review finding 1).
        settings.origin = link.origin.absoluteString
        origin = settings.origin
        isConnected = true
        relayStatus = status
        statusAskedAt = clock()
        problem = nil
        wakeState = nil
        armLook()
        log("Stream ring: this device connected to its relay (as \(deviceID ?? "?"))", .notice)
        if isLive { ClaudeAccountConnector.shared?.refresh() } // the same relay, the same key (round 42)
        if checkAfter { Task { await check(.connected) } }
        return nil
    }

    /// Settings → Stream Ring → Disconnect: the key leaves this device's Keychain; the relay and other devices are
    /// untouched.
    func disconnect() {
        keyStore.remove()
        key = nil
        settings.origin = nil
        forgetConnection()
        log("Stream ring: this device disconnected from its relay", .notice)
        if isLive { ClaudeAccountConnector.shared?.refresh() }
    }

    /// The "starts with Task" switch: the rule is the relay's, the same for every device (review, finding 8), so it is
    /// written there; this device follows what the relay says. Nil when written; otherwise why not.
    func setOnlyStartingWithTask(_ on: Bool) async -> StreamInboxProblem? {
        guard let link else { return .notALink }
        do {
            adopt(try await client.setSettings(InboxSettingsChange(onlyStartingWithTask: on), link: link))
            return nil
        } catch {
            return StreamInboxProblem(error)
        }
    }

    /// A wake word chosen or not (George, 2026-11-23), written to the relay like the rule. The last one chosen stays:
    /// nil, nothing sent. A relay from before the wake words keeps "Task" and says nothing of them: `relayTooOld`.
    ///
    /// The list sent is built from the relay's own, asked for at the moment of the tap (round 37, brief 179), never from
    /// this device's last copy of it: Jarvis switched on at the iPhone and TARS at the Mac within the Mac's next check
    /// lost Jarvis. A relay that can't be asked changes nothing, and the page says why.
    func setWakeWord(_ word: WakeWord, on: Bool) async -> StreamInboxProblem? {
        guard let link else { return .notALink }
        let current: [WakeWord]
        do {
            let status = try await client.status(link: link)
            relayStatus = status
            statusAskedAt = clock()
            adopt(status.settings)
            // A relay from before the rule moved to it says nothing of its settings: this device's copy, and the write
            // below finds it too old.
            current = status.settings?.wakeWords ?? chosenWakeWords
        } catch {
            return StreamInboxProblem(error)
        }
        let words = WakeWord.allCases.filter { $0 == word ? on : current.contains($0) }
        guard !words.isEmpty, words != current else { return nil }
        do {
            let relaySettings = try await client.setSettings(InboxSettingsChange(wakeWords: words), link: link)
            adopt(relaySettings)
            return relaySettings.wakeWords == words ? nil : .relayTooOld
        } catch {
            return StreamInboxProblem(error)
        }
    }

    /// The relay's settings, as a claim or the status brought them.
    private func adopt(_ relaySettings: InboxSettings?) {
        guard let relaySettings else { return }
        onlyStartingWithTask = relaySettings.onlyStartingWithTask
        settings.onlyStartingWithTask = relaySettings.onlyStartingWithTask
        chosenWakeWords = relaySettings.wakeWords
        settings.wakeWords = relaySettings.wakeWords
    }

    /// Where the key stands. Only a key that isn't on this device forgets the relay (review, finding 9): a Keychain
    /// that can't be read yet, before the first unlock after a restart, is "not now".
    private enum LinkState {
        case ready(InboxLink)
        case notConnected
        case keyUnavailable
    }

    private var linkState: LinkState {
        guard isConnected else { return .notConnected }
        guard let origin = settings.origin else {
            // The address went from the settings while this device showed "Connected" (round 37, brief 179): the page
            // and the minute's look follow now, not at the next launch. The key, if any, stays where it is.
            forgetConnection()
            return .notConnected
        }
        if key == nil {
            switch keyStore.read() {
            case .found(let found): key = found
            case .unavailable: return .keyUnavailable
            case .notFound: break
            }
        }
        guard let key, let link = InboxLink(origin: origin, key: key) else {
            // A restored or new device: the key is never backed up. The page shows the link's field again.
            settings.origin = nil
            forgetConnection()
            return .notConnected
        }
        // Never a claim without the device's own id.
        guard case .success = resolveDeviceID(keyOnDevice: true) else { return .keyUnavailable }
        return .ready(link)
    }

    /// This device's id: the Keychain's, beside the key. 0.9.18 and 0.9.19 kept it in the settings, which a backup and
    /// Migration Assistant carry: with the key on this device (it never travels), the id there is this device's own and
    /// moves into the Keychain, so George's devices keep the id their held captures and push tokens hang on. Without the
    /// key (restored, migrated, never connected) it may be another device's and is never adopted: a new one is made, at
    /// Connect. A Keychain that can't be read makes nothing.
    private func resolveDeviceID(keyOnDevice: Bool) -> Result<String, StreamInboxProblem> {
        if let deviceID { return .success(deviceID) }
        let id: String
        switch keyStore.readDeviceID() {
        case .found(let found):
            id = found
        case .unavailable:
            return .failure(.keyUnavailable)
        case .notFound:
            id = (keyOnDevice ? settings.legacyDeviceID : nil) ?? "\(Self.platform)-\(UUID().uuidString.prefix(8))"
            do {
                try keyStore.saveDeviceID(id)
            } catch {
                return .failure(.keychain)
            }
        }
        deviceID = id
        settings.legacyDeviceID = nil
        return .success(id)
    }

    /// Not connected, as the page shows it: the link's field, nothing of the relay's, nothing armed.
    private func forgetConnection() {
        origin = nil
        isConnected = false
        relayStatus = nil
        wakeState = nil
        problem = nil
        unanswered = 0
        armLook()
    }

    /// The relay's address with this device's key, read from the Keychain the first time it is wanted.
    var link: InboxLink? {
        if case .ready(let link) = linkState { return link }
        return nil
    }

    // MARK: - Checking

    /// Claims, adds, acks. Joins a check already running; an automatic one that another just covered doesn't run.
    @discardableResult
    func check(_ reason: Reason) async -> CheckResult {
        if let running { return await running.value }
        let link: InboxLink
        switch linkState {
        case .ready(let ready): link = ready
        case .notConnected: return .didNotRun
        case .keyUnavailable: return finish(CheckResult(problem: .keyUnavailable), reason: reason)
        }
        if reason.isAutomatic, let last = lastAnsweredAt, clock().timeIntervalSince(last) < Self.automaticGap {
            return .didNotRun
        }
        let task = Task { () -> CheckResult in
            let result = await self.perform(link: link, reason: reason)
            // Cleared as the check ends, before anything waiting on it goes on: a wake-up or a test capture waiting for
            // it then starts a check of its own, never joins one that has finished (round 3, finding 2).
            self.running = nil
            return result
        }
        running = task
        return await task.value
    }

    private func perform(link: InboxLink, reason: Reason) async -> CheckResult {
        isChecking = true
        defer { isChecking = false }
        let awake = BackgroundTime(holds: isLive)
        defer { awake.end() }
        guard storeIsReal() else { return finish(CheckResult(problem: .storeUnavailable), reason: reason) }

        // What was handled before but whose ack didn't arrive goes first.
        let unacked = settings.unackedIDs
        if !unacked.isEmpty {
            do {
                _ = try await client.ack(ids: unacked, link: link)
                acked(unacked)
            } catch {
                handToIOS(unacked, link: link)
                return finish(CheckResult(problem: StreamInboxProblem(error)), reason: reason)
            }
        }

        let reply: InboxClaimReply
        do {
            guard let deviceID else { throw StreamInboxProblem.keyUnavailable }
            reply = try await client.claim(device: deviceID, push: pushRegistration, link: link)
        } catch {
            return finish(CheckResult(problem: StreamInboxProblem(error)), reason: reason)
        }
        adopt(reply.settings)
        if let push = reply.push { wakeState = push }

        var result = CheckResult()
        var handled: [String] = []
        var added = settings.addedIDs
        let context = container.mainContext
        settleAddingNote(offered: reply.items, added: &added, in: context)
        for item in reply.items {
            if added.contains(item.id) {
                // Added here before (its ack was lost): never a second task.
                handled.append(item.id)
                result.skipped += 1
                continue
            }
            // A spoken title begins with a capital once quick add has taken its words out ("Task, tomorrow call mom" is
            // "Call mom"; brief 195), as of when it was said. A typed title is never recapitalised: this is the ring's road.
            guard let text = SpokenTask.text(from: item.text, onlyStartingWithTask: onlyStartingWithTask && !item.isTest)
                .map({ Self.quickAddParser(now: min(item.saidAt ?? clock(), clock()), in: context)
                    .capitalizingTitle(in: IntentActions.dictationNormalized($0)) }) else {
                // Left in Stream by the rule, or nothing to add.
                handled.append(item.id)
                result.skipped += 1
                continue
            }
            // Read as of when it was said (review, finding 1): "tomorrow" said at 22:30 and taken at 07:45 is today.
            let said = min(item.saidAt ?? clock(), clock())
            // George's own unsaved edits stay as they are; only what this capture inserts is taken out if it fails.
            let before = Set(context.insertedModelsArray.map(\.persistentModelID))
            settings.addingNow = .init(id: item.id, title: Self.expectedTitle(text, now: said, in: context), startedAt: clock())
            do {
                let taskID = try addTask(text, said, context)
                // Said earlier than now: a reminder that fell due between the words and their arrival goes off now
                // (round 3, finding 1; `NotificationPlan.Arrival`).
                let arrived = clock()
                if said < arrived {
                    NotificationPlan.recordArrival(.init(taskID: taskID, saidAt: said, arrivedAt: arrived), defaults: settings.defaults)
                }
                added.append(item.id)
                handled.append(item.id)
                result.added += 1
                // Written at once: a kill before the ack neither adds it again nor forgets to ack it.
                settings.addedIDs = added
                settings.unackedIDs = handled
                settings.addingNow = nil
            } catch IntentFailure.emptyTitle {
                settings.addingNow = nil
                handled.append(item.id)
                result.skipped += 1
            } catch {
                // The save threw with the task (and any Group or label it made) still inserted: a later save would
                // write it, and the retry would add it again (review, finding 5). Never `rollback()`.
                for model in context.insertedModelsArray where !before.contains(model.persistentModelID) {
                    context.delete(model)
                }
                settings.addingNow = nil
                result.failed += 1
            }
        }
        settings.unackedIDs = handled
        if result.failed > 0 { result.problem = .notSaved(result.failed) }
        if !handled.isEmpty {
            do {
                _ = try await client.ack(ids: handled, link: link)
                acked(handled)
            } catch {
                result.problem = result.problem ?? StreamInboxProblem(error)
                handToIOS(handled, link: link)
            }
        }

        let now = clock()
        if let last = reply.lastReceivedAt ?? reply.items.compactMap(\.receivedAt).max() {
            lastCaptureAt = last
            settings.lastCaptureAt = last
        }
        settings.countAdded(result.added, now: now)
        if result.added > 0 { await letItReachICloud() }
        // In the background (a cold launch for a push or a refresh) the seconds belong to the capture: no status then.
        if isActive(), reason.asksStatus || statusAskedAt.map({ now.timeIntervalSince($0) > Self.statusEvery }) ?? true {
            await refreshStatus()
        }
        return finish(result, reason: reason)
    }

    /// The relay has these ids: nothing waits to be acked, and none is in flight with iOS any more.
    private func acked(_ ids: [String]) {
        settings.unackedIDs = []
        let done = Set(ids)
        if settings.ackSending.contains(where: done.contains) { settings.ackSending = settings.ackSending.filter { !done.contains($0) } }
    }

    /// An ack that didn't reach the relay, handed to iOS as a background upload, which it finishes after the app is
    /// suspended or quit (round 3, finding 4): once while it is in flight. Its success takes exactly its ids out of
    /// `unackedIDs` (`StreamInboxSettings.ackFinished`); until then the next check still sends them first (the relay
    /// counts an id once), and a capture offered again meanwhile is never added twice (`addedIDs`). The note written
    /// before a save (`addingNow`) is about that save, not its ack, and isn't touched.
    private func handToIOS(_ ids: [String], link: InboxLink) {
        guard let ackSender else { return }
        let inFlight = Set(settings.ackSending)
        let fresh = ids.filter { !inFlight.contains($0) }
        guard !fresh.isEmpty else { return }
        settings.ackSending += fresh
        ackSender.send(ids: fresh, link: link)
    }

    /// The note written before a save, still there: the app stopped between the save and writing the id down. The task
    /// it was making is looked for by its title and time; found, the capture counts as added (acked, never added twice).
    private func settleAddingNote(offered items: [InboxItem], added: inout [String], in context: ModelContext) {
        guard let note = settings.addingNow else { return }
        guard items.contains(where: { $0.id == note.id }) else {
            // Not offered: handed over meanwhile. The note is dropped once it is old.
            if clock().timeIntervalSince(note.startedAt) > 3600 { settings.addingNow = nil }
            return
        }
        let title = note.title
        let named = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title }))) ?? []
        if named.contains(where: { note.couldHaveMade(title: $0.title, createdAt: $0.createdAt) }), !added.contains(note.id) {
            added.append(note.id)
            settings.addedIDs = added
            log("Stream ring: a capture's task was found saved before the app stopped; it isn't added again", .notice)
        }
        settings.addingNow = nil
    }

    /// The relay's own trouble, for the status line while connected (review, finding 3): an answer from Stream it
    /// couldn't read, a webhook body it couldn't read, a sign-in it can't renew. Nil when all is well.
    var relayTrouble: String? {
        guard let status = relayStatus else { return nil }
        if let stream = status.stream, stream.approvedAt != nil, let error = stream.lastError { return error }
        if status.stream?.connected == true, status.stream?.refreshable == false { return StreamRingWords.notRenewable }
        if status.webhook?.lastResult == "invalid" { return StreamRingWords.webhookUnreadable }
        return nil
    }

    private func finish(_ result: CheckResult, reason: Reason) -> CheckResult {
        let now = clock()
        lastCheckedAt = now
        settings.lastCheckedAt = now
        addedToday = settings.addedToday(now: now)
        problem = result.problem
        // The relay's answer, or none (review finding 2): a check that got none leaves something pending, and opens no
        // gap for the next.
        if result.problem?.isNoAnswer == true {
            unanswered += 1
        } else if result.problem?.askedNothing != true {
            unanswered = 0
            lastAnsweredAt = now
        }
        armLook()
        let named = result.problem.map { String(describing: $0) } ?? "none"
        Self.osLog.notice("inbox check (\(reason.rawValue, privacy: .public)): added \(result.added), skipped \(result.skipped), not saved \(result.failed), problem \(named, privacy: .public)")
        // Counts only, never a capture's words (the sync log promises it). A problem once, until it changes.
        if result.added + result.skipped + result.failed > 0 {
            var parts = ["\(result.added) added"]
            if result.skipped > 0 { parts.append("\(result.skipped) left out (the rule, empty, or added before)") }
            if result.failed > 0 { parts.append("\(result.failed) not saved, offered again next time") }
            log("Stream ring: \(parts.joined(separator: ", ")) (\(reason.rawValue))", result.failed > 0 ? .error : .notice)
        }
        if let problem = result.problem, problem != loggedProblem {
            log("Stream ring: \(problem.words)", .error)
        }
        loggedProblem = result.problem
        return result
    }

    /// The relay's status: what waits, where captures come from, the Stream connection, the fields of the last one.
    func refreshStatus() async {
        guard let link else { return }
        do {
            let status = try await client.status(link: link)
            relayStatus = status
            adopt(status.settings)
            statusAskedAt = clock()
        } catch {
            if problem == nil { problem = StreamInboxProblem(error) }
        }
    }

    /// Settings → Send a test capture: the relay keeps one as if Stream had sent it, then this device checks.
    func sendTest() async -> StreamInboxProblem? {
        guard let link else { return nil }
        do {
            try await client.test(link: link)
        } catch {
            let problem = StreamInboxProblem(error)
            self.problem = problem
            return problem
        }
        // A check already under way claimed before the test was kept: this one comes after it.
        _ = await running?.value
        return await check(.test).problem
    }

    /// Settings → Reconnect Stream…: a one-time link to Stream's sign-in, opened in the browser.
    func streamConnectLink() async -> Result<URL, StreamInboxProblem> {
        guard let link else { return .failure(.notALink) }
        do {
            return .success(try await client.connectLink(link: link).url)
        } catch {
            return .failure(StreamInboxProblem(error))
        }
    }

    // MARK: - Wake-ups

    /// The device's push token from `SyncAppDelegate` (the same registration CloudKit's pushes use), kept in hex; each
    /// claim gives it to the relay, which wakes this device when a capture arrives.
    static func pushTokenArrived(_ token: Data) {
        if let shared {
            shared.pushTokenArrived(hex(token))
        } else {
            pushTokenArrived(token, defaults: AppGroup.defaults)
        }
    }

    /// The token kept in these settings, for the next claim (the tests, and the app before its inbox has started).
    static func pushTokenArrived(_ token: Data, defaults: UserDefaults) {
        StreamInboxSettings(defaults: defaults).pushToken = hex(token)
    }

    private static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// A token this device hadn't goes to the relay at once (round 37, brief 179): with no clock ticking, the next check
    /// might be hours away, and the relay would keep pushing to the dead one. The same token again asks nothing.
    func pushTokenArrived(_ hex: String) {
        heardToken = hex
        guard settings.pushToken != hex else { return }
        settings.pushToken = hex
        checkSoon(.newPushToken)
    }

    /// What each claim says of this device's push token, and which of Apple's push services it belongs to.
    private var pushRegistration: InboxPushRegistration? {
        guard let token = settings.pushToken, !token.isEmpty else { return nil }
        return InboxPushRegistration(token: token, environment: pushEnvironment(), platform: Self.platformName)
    }

    /// The push service this build's tokens belong to, read once from what it was signed with (round 3, finding 3), not
    /// from whether it is a Debug build: an Xcode Run in Release is signed for development, and its token is a
    /// development one.
    static func signedPushEnvironment() -> InboxPushRegistration.Environment { signed }

    private static let signed: InboxPushRegistration.Environment = {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        return pushEnvironment(profile: embeddedProfile(), isSimulator: isSimulator)
    }()

    /// The provisioning profile Xcode embeds in what it builds; none in an app from TestFlight or the App Store on the
    /// iPhone.
    nonisolated static func embeddedProfile(bundle: Bundle = .main) -> Data? {
        #if os(macOS)
        try? Data(contentsOf: bundle.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile"))
        #else
        try? Data(contentsOf: bundle.bundleURL.appendingPathComponent("embedded.mobileprovision"))
        #endif
    }

    /// The profile's `aps-environment` (the Mac's `com.apple.developer.aps-environment`), read from the plist inside its
    /// signature: "development" is the sandbox service; anything else, or no profile (TestFlight and the App Store), is
    /// production. The simulator's tokens are the sandbox's.
    nonisolated static func pushEnvironment(profile: Data?, isSimulator: Bool) -> InboxPushRegistration.Environment {
        if isSimulator { return .development }
        guard let profile, let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound],
                                                                       format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return .production }
        let value = (entitlements["aps-environment"] ?? entitlements["com.apple.developer.aps-environment"]) as? String
        return value == "development" ? .development : .production
    }

    /// The relay's wake-up push: `{"aps":{"content-available":1},"hitlist":{"inbox":1}}`. Any other push (CloudKit's,
    /// the engine's, Shared Tasks') is not the inbox's.
    nonisolated static func isWakePush(_ userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo["hitlist"] as? [AnyHashable: Any])?["inbox"] != nil
    }

    /// How long a wake-up's check may hold the push handler: iOS gives a push 30 s, a launch that comes first among them, and then ends
    /// the app. (Claude's questions, which the same handler waits for, have as long: `ClaudeAccountConnector.wokenAtMost`.)
    static let wakeLimit: Duration = .seconds(23)
    /// This inbox's limit (the tests' is shorter).
    @ObservationIgnored var wakeLimit: Duration = StreamInbox.wakeLimit

    /// A wake-up push: its own check runs (after any already under way, which claimed before this capture), and the
    /// answer comes once that has finished or at `wakeLimit`, whichever is first. The wait for the check under way is
    /// inside the limit (round 3, finding 2): one a CloudKit wake started on a weak signal took 30-80 s. What is still
    /// running at the limit goes on under its own background time.
    func handleWakePush() async -> WakeResult {
        guard isConnected else { return .noData }
        let checking = Task { () -> CheckResult in
            _ = await self.running?.value
            return await self.check(.wakePush)
        }
        let limit = wakeLimit
        let result: CheckResult? = await withCheckedContinuation { (answer: CheckedContinuation<CheckResult?, Never>) in
            let once = FirstAnswer(answer)
            Task { once.give(await checking.value) }
            Task {
                try? await Task.sleep(for: limit)
                once.give(nil)
            }
        }
        guard let result else { return .noData }
        if result.added > 0 { return .newData }
        return result.problem == nil || result.problem == .notSaved(result.failed) ? .noData : .failed
    }

    /// From the push handler: the app's inbox, or nothing to do.
    static func handleWakePush(_ userInfo: [AnyHashable: Any]) async -> WakeResult {
        guard let inbox = shared else { return .noData }
        return await inbox.handleWakePush()
    }

    #if os(iOS)
    /// From `SyncAppDelegate`: iOS finished the inbox's background ack and woke the app to say how it went. False for
    /// a session that isn't the inbox's.
    nonisolated static func handleBackgroundEvents(identifier: String, completion: @escaping () -> Void) -> Bool {
        BackgroundAck.shared.handleEvents(identifier: identifier, completion: completion)
    }
    #endif

    /// The status line's word on wake-ups (iPhone and iPad; the Mac asks whenever it is activated or wakes, and every
    /// minute while its wake-ups aren't known to work): on, or what stops them. Nil while the relay has no Apple push key
    /// (they are off, not wrong).
    var wakeWords: String? {
        #if os(iOS)
        wakeWords(for: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        #else
        nil
        #endif
    }

    /// The words for a device of this kind ("iPhone"), whichever platform asks (the tests ask on the Mac too).
    func wakeWords(for device: String) -> String? {
        StreamRingWords.wake(device: device, configured: wakeState?.configured ?? relayStatus?.push?.configured ?? false,
                             hasToken: settings.pushToken?.isEmpty == false, state: wakeState, now: clock())
    }

    // MARK: - The background

    /// A task added while the iPhone app is in the background: a sync now on HITList's own engine (bounded), or a few
    /// seconds for the mirror's export, the reminders' and the widgets' debounces, before the system suspends the app.
    private func letItReachICloud() async {
        #if os(iOS)
        guard isLive, UIApplication.shared.applicationState != .active else { return }
        if let engine = SyncEngine.shared, engine.isStarted {
            _ = await engine.syncWithin(.seconds(10), reason: "the Stream ring's captures")
        } else {
            try? await Task.sleep(for: .seconds(5))
        }
        #endif
    }

    #if os(macOS)
    private static let platform = "Mac"
    static let platformName = "macOS"
    #else
    private static var platform: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    static var platformName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS" }
    #endif

    /// Resumes a continuation once, with whichever answer comes first (`handleWakePush`).
    private final class FirstAnswer<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value, Never>?
        init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }
        func give(_ value: Value) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: value)
        }
    }
}

#if os(iOS)
extension StreamInbox.WakeResult {
    /// The push handler's answer to iOS.
    var fetchResult: UIBackgroundFetchResult {
        switch self {
        case .newData: .newData
        case .noData: .noData
        case .failed: .failed
        }
    }
}
#endif

/// The iPhone's background time around a check, or around Claude's questions (`ClaudeAccountConnector`): the app stays awake
/// until it ends (or the system's time does), whatever moved it to the background meanwhile. Nothing on the Mac.
@MainActor
final class BackgroundTime {
    #if os(iOS)
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    #endif

    init(holds: Bool, name: String = "Stream ring inbox") {
        #if os(iOS)
        guard holds else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
        #endif
    }

    func end() {
        #if os(iOS)
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
        #endif
    }
}
