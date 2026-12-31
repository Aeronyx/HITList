#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Foundation
import OSLog

/// Whether a newer HITList is out (brief 186 on the Mac; round 45 on the iPhone and iPad too). One observable thing: the card that
/// slides in once for each version (`NoticeDesk`), the dot on Settings and the row at its top all read it.
///
/// - **Ready**, on the Mac alone: a newer build is on disk, and a restart uses it. Read when the app becomes active, when the Mac
///   wakes, and when the bundle changes (`BundleWatch`). The first sighting of each newer build is one line in the app's log
///   (category storage).
/// - **Released**: a newer version is out and not here yet. Asked from outside at launch and on coming forward, no sooner than four
///   hours after the last answer, and only by a TestFlight or App Store build on the real store (`AppUpdateRules.source`). Any
///   failure is silence. Kept: when the last check was, what it said and whom it asked (believed only by a build that asks the same),
///   after no answer when it was tried, and which version the card has told of.
/// - Nothing is armed at rest: no timer, no poll; events only.
@MainActor
@Observable
final class AppUpdate {
    /// What the app reads; created by `start()` at launch.
    private(set) static var shared: AppUpdate?

    private(set) var state: AppUpdateState = .none
    /// Why Update and Restart or Open … did nothing; cleared when the dot's card opens and when the state changes.
    private(set) var problem: AppUpdateProblem?
    /// The lines written for newer builds seen on disk, one per build (tests read them).
    @ObservationIgnored private(set) var sightings: [String] = []

    enum Keys {
        /// When the last answer came (round 45: a moment; until 1.0.3 "appUpdate.lastCheckDay" held the day).
        static let lastCheck = "appUpdate.lastCheck"
        static let lastRelease = "appUpdate.lastRelease"
        /// When the last check with no answer was made: the next waits an hour. An answer removes it (brief 197, F5).
        static let lastAttempt = "appUpdate.lastAttempt"
        /// Whom the last answered check asked (`AppUpdateSource.rawValue`), written with its day and its release
        /// (brief 197, F4): the two are believed only by a build that asks the same source.
        static let lastSource = "appUpdate.lastSource"
        /// The version the card has told of (`AppUpdateWords.versionText`): once each.
        static let told = "appUpdate.told"
    }

    /// What the sync log says when Update and Restart relaunches (`SyncRecovery.relaunch`'s reason).
    static let relaunchReason = "Relaunching into the newer build on disk (Update and Restart)"

    /// Why the state was read again: written into the sighting's line, so the supervisor learns which event saw it.
    enum Moment: String {
        case launch, becameActive = "became active", wake = "the Mac woke", bundleChanged = "the bundle changed"
        /// The outside check came back, answered or not (brief 197, F7): the fetch may end seconds after becoming active.
        case checked = "the update check ended"
    }

    struct Environment {
        var running: AppBuild
        #if os(macOS)
        var bundleURL: URL
        #endif
        var defaults: UserDefaults
        var now: () -> Date
        /// Whom the outside check asks; nil: nobody (a Debug build, a side store, a build from Xcode).
        var source: AppUpdateSource?
        /// Debug: the outside check asks this file instead, at each launch (`-appUpdateFeed`).
        var feedURL: URL?
        /// Debug: the state is this, whatever is read (`-appUpdateState`).
        var forced: AppUpdateState?
        var fetch: (URL) async -> Data?
        #if os(macOS)
        var cardOpen: () -> Bool
        var somethingPresented: () -> Bool
        var relaunchReopensStore: Bool
        /// Relaunches the app, calling the closure if no new instance appeared (`SyncRecovery.relaunch`).
        var relaunch: (@escaping @MainActor () -> Void) -> Void
        /// Opens the app with this bundle id; false when it is not on this Mac.
        var open: (String) -> Bool
        /// Opens a URL (the App Store's Updates page); false when the system would not.
        var openURL: (URL) -> Bool = { _ in false }
        #else
        /// Leaves for TestFlight or the App Store; false when iOS would not.
        var leave: @MainActor (URL) async -> Bool
        #endif
        /// Where the card slides in; nil: the app's.
        var desk: NoticeDesk? = nil
        /// The whole answer, as the live request tells it (round 3): an answer, a 404 from the host asked, or none.
        /// Nil: `fetch`'s data is an answer and its nil is none (the tests' short form).
        var outcome: ((URL) async -> AppUpdateFetchOutcome)? = nil
    }

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var release: AppRelease?
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var seenBuild: Int?
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var askedThisLaunch = false
    /// Update was pressed on the card: what keeps it from working is said there again.
    @ObservationIgnored private var pressedOnTheCard = false
    #if os(macOS)
    @ObservationIgnored private var watch: BundleWatch?
    #endif
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    init(environment: Environment) {
        self.environment = environment
        lastAttempt = environment.defaults.object(forKey: Keys.lastAttempt) as? Date
        // Brief 197, F4: what the last answer said is believed only from the source that said it. A Mac that moves
        // from the TestFlight build to the App Store build (one app group) does not read the project's file as an App
        // Store version, and asks the App Store that day; what 0.9.21 kept names no source and is asked again once.
        let kept = environment.defaults.string(forKey: Keys.lastSource).flatMap(AppUpdateSource.init(rawValue:))
        guard let kept, kept == Self.asking(environment) else { return }
        lastCheck = environment.defaults.object(forKey: Keys.lastCheck) as? Date
        if let data = environment.defaults.data(forKey: Keys.lastRelease) {
            release = try? JSONDecoder().decode(AppRelease.self, from: data)
        }
    }

    // MARK: - Starting

    /// Called once from `HITListApp.init`: listens for the app's activation, which the launch is one of; on the Mac it also reads the
    /// disk, watches the bundle and hears the Mac wake. Never in a process hosting unit tests (review 1, item 9).
    static func start(environment processEnvironment: [String: String] = ProcessInfo.processInfo.environment) {
        guard shared == nil, processEnvironment["XCTestConfigurationFilePath"] == nil else { return }
        let update = AppUpdate(environment: .live)
        shared = update
        update.begin()
    }

    private func begin() {
        refresh(.launch)
        #if os(macOS)
        let watch = BundleWatch(bundleURL: environment.bundleURL) { [weak self] in self?.refresh(.bundleChanged) }
        watch.arm()
        self.watch = watch
        Self.log.notice("Update: watching \(watch.armedCount, privacy: .public) paths of the bundle; its folder \(watch.watchesFolder ? "too" : "not (the sandbox)", privacy: .public)")
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(.wake) }
        })
        let becameActive = NSApplication.didBecomeActiveNotification
        #else
        let becameActive = UIApplication.didBecomeActiveNotification
        #endif
        observers.append(NotificationCenter.default.addObserver(forName: becameActive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh(.becameActive)
                Task { await self.checkOutsideIfDue() }
            }
        })
    }

    // MARK: - Reading

    /// Reads the bundle on disk (the Mac's) and settles the state from it and from what the last outside check said.
    func refresh(_ moment: Moment) {
        if let forced = environment.forced {
            if state != forced {
                state = forced
                tell()
            }
            return
        }
        let now = environment.now()
        #if os(macOS)
        let onDisk = AppUpdateRules.buildOnDisk(bundleURL: environment.bundleURL)
        #else
        let onDisk: AppBuild? = nil // iOS closes the app to put a new one in its place
        #endif
        if let onDisk, AppUpdateRules.isNewer(onDisk, than: environment.running), seenBuild != onDisk.build {
            seenBuild = onDisk.build
            let line = "Update: a newer build is on disk, \(AppInfo.label(version: onDisk.version, build: String(onDisk.build))), "
                + "running \(AppInfo.label(version: environment.running.version, build: String(environment.running.build))); "
                + "seen at \(now.formatted(.iso8601)) when \(moment.rawValue)"
            sightings.append(line)
            Self.log.notice("\(line, privacy: .public)")
        }
        let next = AppUpdateRules.state(running: environment.running, onDisk: onDisk, release: release,
                                        source: currentSource, now: now)
        if next != state {
            state = next
            problem = nil
            tell()
        }
    }

    // MARK: - Telling

    /// The card, once for each version (the same one released and then ready on the Mac's disk is one version). Whatever comes of it,
    /// the dot and the row in Settings stay until the update is in.
    private func tell() {
        let desk = environment.desk ?? .shared
        guard let version = AppUpdateWords.versionText(state, running: environment.running),
              environment.defaults.string(forKey: Keys.told) != version else { return desk.withdraw(.update) }
        desk.offer(notice(detail: AppUpdateWords.cardDetail(state)) { [weak self] in
            self?.environment.defaults.set(version, forKey: Keys.told)
        })
    }

    private func notice(detail: String?, shown: @escaping @MainActor () -> Void = {}) -> Notice {
        Notice(topic: .update, symbol: "arrow.down.circle", title: AppUpdateWords.cardTitle(state, running: environment.running),
               detail: detail, action: AppUpdateWords.update, holds: { [weak self] in self?.state.isNone == false }, shown: shown,
               act: { [weak self] in self?.act(onTheCard: true) })
    }

    /// What kept Update from working: said where it was pressed.
    private func fail(_ reason: AppUpdateProblem) {
        problem = reason
        guard pressedOnTheCard, let version = AppUpdateWords.versionText(state, running: environment.running) else { return }
        (environment.desk ?? .shared).say(notice(detail: reason.sentence(version: version)))
    }

    /// The problem as it stands now: "close the open card" no longer, once no card or sheet is open.
    var shownProblem: AppUpdateProblem? {
        #if os(macOS)
        if problem == .typing, AppUpdateRules.mayRestart(cardOpen: environment.cardOpen(), presented: environment.somethingPresented()) {
            return nil
        }
        #endif
        return problem
    }

    /// The dot's card opened: what the last click met is not said again until a click meets it again.
    func cardOpened() {
        if problem != nil { problem = nil }
    }

    private var currentSource: AppUpdateSource? { Self.asking(environment) }

    /// Whom this build asks: its source, or for a Debug feed the source it stands in for.
    private static func asking(_ environment: Environment) -> AppUpdateSource? {
        environment.feedURL != nil ? (environment.source ?? .projectFile) : environment.source
    }

    // MARK: - Asking outside

    /// One answered check every four hours (a Debug feed: one check a launch), and only with somebody to ask. A check that gets no
    /// answer is silence: nothing is shown about it, what the last good check said still stands, and it asks again at a
    /// later activation, no sooner than an hour on (review 1, item 1).
    func checkOutsideIfDue() async {
        guard environment.forced == nil, let source = currentSource, !checking else { return }
        let url: URL
        if let feed = environment.feedURL {
            guard !askedThisLaunch else { return }
            url = feed
        } else {
            guard AppUpdateRules.isDue(lastCheck: lastCheck, lastAttempt: lastAttempt, now: environment.now()) else { return }
            url = source == .projectFile ? AppUpdateRules.projectFileURL
                : AppUpdateRules.lookupURL(bundleID: Bundle.main.bundleIdentifier ?? "com.trammells.hitlist")
        }
        checking = true
        defer { checking = false }
        askedThisLaunch = true
        let attempt = environment.now()
        let fetched: AppUpdateFetchOutcome
        if let outcome = environment.outcome {
            fetched = await outcome(url)
        } else {
            fetched = await environment.fetch(url).map { .answer($0) } ?? .noAnswer
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.trammells.hitlist"
        switch AppUpdateRules.interpret(fetched, source: source, bundleID: bundleID) {
        case .answered(let said):
            // An answer holds, whatever it says (round 3): a release, nothing newer, nothing published.
            lastCheck = attempt
            release = said
            environment.defaults.set(attempt, forKey: Keys.lastCheck)
            environment.defaults.set(source.rawValue, forKey: Keys.lastSource)
            if let said, let encoded = try? JSONEncoder().encode(said) {
                environment.defaults.set(encoded, forKey: Keys.lastRelease)
            } else {
                environment.defaults.removeObject(forKey: Keys.lastRelease)
            }
            // The hour's wait is for attempts with no answer (brief 197, F5).
            lastAttempt = nil
            environment.defaults.removeObject(forKey: Keys.lastAttempt)
            Self.log.notice("Update check: \(said.map { "\($0.version) (\($0.build.map(String.init) ?? "-"))" } ?? "nothing published", privacy: .public)")
        case .noAnswer:
            // No answer: nothing shown, what the last answer said stands, and an hour on it may ask again.
            lastAttempt = attempt
            environment.defaults.set(attempt, forKey: Keys.lastAttempt)
            Self.log.notice("Update check: no answer")
        }
        refresh(.checked)
    }

    // MARK: - Acting

    /// Update, wherever it is pressed: the Mac restarts into a build that is on its disk; otherwise TestFlight or the App Store opens.
    func act(onTheCard: Bool = false) {
        pressedOnTheCard = onTheCard
        #if os(macOS)
        if case .ready = state { return restart() }
        #endif
        openStore()
    }

    #if os(macOS)
    /// Update and Restart: relaunches into the build on disk. Never over a card or a sheet a person may be typing in,
    /// and never when the relaunch would not reopen this store.
    func restart() {
        guard case .ready(let build) = state else { return }
        guard AppUpdateRules.mayRestart(cardOpen: environment.cardOpen(), presented: environment.somethingPresented()) else {
            return fail(.typing)
        }
        guard environment.relaunchReopensStore else { return fail(.sideStore) }
        problem = nil
        Self.log.notice("Update and Restart: relaunching into \(AppInfo.label(version: build.version, build: String(build.build)), privacy: .public)")
        environment.relaunch { [weak self] in self?.fail(.failed) }
    }

    /// The App Store's own Updates page; when the system will not open it, the App Store itself.
    static let appStoreUpdatesURL = URL(string: "macappstore://showUpdatesPage")!
    #endif

    /// TestFlight or the App Store. Mac: TestFlight by its id, the store's Updates page (else the store); when the system then puts the
    /// build on disk, ready takes over. iPhone and iPad: at HITList, where the answer said how (`AppUpdateRules.storeURL`).
    func openStore() {
        guard case .released(let release, let source) = state else { return }
        #if os(macOS)
        let opens = (source == .appleLookup && environment.openURL(Self.appStoreUpdatesURL))
            || environment.open(source == .projectFile ? AppUpdateWords.testFlightID : AppUpdateWords.appStoreID)
        if opens { problem = nil } else { fail(.storeMissing(source)) }
        #else
        problem = nil
        let url = AppUpdateRules.storeURL(source, appID: release.appID)
        Task { if !(await environment.leave(url)) { fail(.storeMissing(source)) } }
        #endif
    }
}

/// Why the card's button did nothing, in the card's words.
enum AppUpdateProblem: Equatable {
    case typing
    case failed
    case sideStore
    case storeMissing(AppUpdateSource)

    @MainActor func sentence(version: String) -> String {
        switch self {
        case .typing: return AppUpdateWords.typing
        case .failed: return "HITList couldn't restart itself. Quit it and open it again to use \(version)."
        case .sideStore: return "This run's side store isn't reopened by a restart. Quit it and start it again from its launcher."
        case .storeMissing(let source): return "\(source == .projectFile ? "TestFlight" : "The App Store") isn't on this \(AppUpdateWords.device)."
        }
    }
}

/// The words of the card, the dot, the dot's own card (the Mac's sidebar) and the row in Settings, in one place.
enum AppUpdateWords {
    static let testFlightID = "com.apple.TestFlight"
    static let appStoreID = "com.apple.AppStore"
    /// True for both things that hold a restart (brief 197, review 1): a card a person types in, and an import or a
    /// read of Todoist that runs on with no card on screen.
    static let typing = "Close the open card, or let the import finish, first: HITList doesn't restart over unsaved work."

    #if os(macOS)
    static let device = "Mac"
    #else
    @MainActor static var device: String { DevicePermissions.device }
    #endif

    /// The card (round 45; George: "just the fact that an update is out"): the same words whichever way it is out.
    static let update = "Update"

    static func cardTitle(_ state: AppUpdateState, running: AppBuild) -> String {
        versionText(state, running: running).map { "HITList \($0) is out" } ?? ""
    }

    /// Only where the button does something to HITList itself.
    static func cardDetail(_ state: AppUpdateState) -> String? {
        if case .ready = state { "HITList restarts to use it" } else { nil }
    }

    /// The version as a person tells it apart: "0.9.22", or "0.9.21 (37)" when only the build moved.
    static func versionText(_ state: AppUpdateState, running: AppBuild) -> String? {
        switch state {
        case .none: return nil
        case .ready(let build):
            return build.version == running.version ? AppInfo.label(version: build.version, build: String(build.build)) : build.version
        case .released(let release, _):
            if release.version == running.version, let build = release.build { return AppInfo.label(version: release.version, build: String(build)) }
            return release.version
        }
    }

    /// "HITList 0.9.22 is ready." / "HITList 0.9.22 is out."
    static func title(_ state: AppUpdateState, running: AppBuild) -> String {
        guard let version = versionText(state, running: running) else { return "" }
        if case .ready = state { return "HITList \(version) is ready." }
        return "HITList \(version) is out."
    }

    /// The sentence under the title (the supervisor's words, review 1, item 4): nothing about what the system installs by
    /// itself or when, which is not the same for every tester.
    static func detail(_ state: AppUpdateState) -> String {
        switch state {
        case .none: return ""
        case .ready: return "Restart to start using it."
        case .released(_, .projectFile): return "Update it in TestFlight; a new build can take a day to appear there."
        case .released(_, .appleLookup): return "Update it in the App Store."
        }
    }

    static func button(_ state: AppUpdateState) -> String? {
        switch state {
        case .none: return nil
        case .ready: return "Update and Restart"
        case .released(_, .projectFile): return "Open TestFlight"
        case .released(_, .appleLookup): return "Open App Store"
        }
    }

    /// The dot's tooltip and VoiceOver label.
    static func dotLabel(_ state: AppUpdateState, running: AppBuild) -> String {
        guard let version = versionText(state, running: running) else { return "" }
        if case .ready = state { return "Update ready: HITList \(version). Restart to use it." }
        return "Update out: HITList \(version)"
    }
}

extension AppUpdate.Environment {
    /// Who may be asked, and what a Debug build says of it instead (`-appUpdateState`, `-appUpdateFeed`).
    private struct Asks {
        var source: AppUpdateSource?
        var feedURL: URL?
        var forced: AppUpdateState?

        init(running: AppBuild) {
            let suffix = SyncStoreGuard.validSuffix(ProcessInfo.processInfo.environment[SyncStoreGuard.suffixVariable])
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            forced = AppUpdateRules.forcedState(arguments: arguments, running: running)
            feedURL = AppUpdateRules.feedOverride(arguments: arguments)
            if feedURL != nil { source = AppUpdateRules.forcedSource(arguments: arguments) }
            #else
            source = AppUpdateRules.source(channel: SyncEnvironment.current.channel, isDebugBuild: false, storeSuffix: suffix)
            #endif
        }
    }

    /// This process: its own build, this store's settings, the channel's source; on the Mac its own bundle too.
    @MainActor
    static var live: AppUpdate.Environment { make() }

    #if os(macOS)
    /// The live environment; `relauncher` is the relaunch it uses (`SyncRecovery.relaunch`; tests pass their own).
    @MainActor
    static func make(relauncher: @escaping (String, @escaping @MainActor () -> Void) -> Void = { reason, failed in
        MainActor.assumeIsolated { SyncRecovery.relaunch(reason: reason, failed: failed) }
    }) -> AppUpdate.Environment {
        let asks = Asks(running: AppUpdate.runningBuild)
        let baked = Bundle.main.object(forInfoDictionaryKey: "HITListWidgetSuffix") as? String
        return AppUpdate.Environment(
            running: AppUpdate.runningBuild,
            bundleURL: Bundle.main.bundleURL,
            defaults: AppGroup.defaults,
            now: { Date() },
            source: asks.source,
            feedURL: asks.feedURL,
            forced: asks.forced,
            fetch: { _ in nil },
            cardOpen: { AppUpdateRules.anyCardOpen },
            somethingPresented: { SyncEngineMoveFinish.isSomethingPresented },
            relaunchReopensStore: AppUpdateRules.relaunchReopensStore(storeName: ModelContainerFactory.storeName, bakedSuffix: baked),
            relaunch: { failed in relauncher(AppUpdate.relaunchReason, failed) },
            open: { id in
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return true
            },
            openURL: { url in NSWorkspace.shared.open(url) },
            outcome: { url in await AppUpdateFetch.get(url) })
    }
    #else
    @MainActor
    static func make() -> AppUpdate.Environment {
        let asks = Asks(running: AppUpdate.runningBuild)
        return AppUpdate.Environment(running: AppUpdate.runningBuild, defaults: AppGroup.defaults, now: { Date() }, source: asks.source,
                                     feedURL: asks.feedURL, forced: asks.forced, fetch: { _ in nil },
                                     leave: { url in await UIApplication.shared.open(url) },
                                     outcome: { url in await AppUpdateFetch.get(url) })
    }
    #endif
}

/// The outside check's one request: a plain GET (`AppUpdateRules.request`), a redirect only to the same host, an
/// answer read only when `AppUpdateRules.accepts` it, and never more than `maxBody` bytes of it.
enum AppUpdateFetch {
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let asked: URL
        init(asked: URL) { self.asked = asked }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map { AppUpdateRules.redirectAllowed(from: asked, to: $0) } == true ? request : nil)
        }
    }

    /// `configuration`: the live one is `AppUpdateRules.sessionConfiguration` (ephemeral, no cookies, no cache); tests
    /// add a stub `URLProtocol` to it. A body over `maxBody` is refused whole, never cut (half a file could parse).
    static func get(_ url: URL, configuration: URLSessionConfiguration = AppUpdateRules.sessionConfiguration) async -> AppUpdateFetchOutcome {
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url), data.count <= AppUpdateRules.maxBody else { return .noAnswer }
            return .answer(data)
        }
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        guard let (bytes, response) = try? await session.bytes(for: AppUpdateRules.request(for: url), delegate: Redirects(asked: url))
        else { return .noAnswer }
        if AppUpdateRules.isNotFound(response, asked: url) {
            bytes.task.cancel()
            return .notFound
        }
        guard AppUpdateRules.accepts(response, asked: url) else {
            bytes.task.cancel()
            return .noAnswer
        }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > AppUpdateRules.maxBody { bytes.task.cancel(); return .noAnswer }
            }
        } catch { return .noAnswer }
        return .answer(data)
    }
}
