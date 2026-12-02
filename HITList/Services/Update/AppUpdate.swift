#if os(macOS)
import AppKit
import Foundation
import OSLog

/// Brief 186: whether a newer HITList is ready on this Mac (a newer build on disk: restart to use it) or released (a
/// newer version is out, not on this Mac yet). One observable thing; the sidebar's dot and Settings → About read it.
///
/// - **Ready** is read from the disk when the app becomes active, when the Mac wakes, and when the bundle changes
///   (`BundleWatch`). The first sighting of each newer build is one line in the app's log (category storage).
/// - **Released** is asked from outside at most once a day, on becoming active, and only by a TestFlight or App Store
///   build on the real store (`AppUpdateRules.source`). Any failure is silence. Kept: the day of the last check, what
///   it said and whom it asked (believed only by a build that asks the same), and after no answer when it was tried.
/// - Nothing is armed at rest: no timer, no poll; events only.
@MainActor
@Observable
final class AppUpdate {
    /// What the app reads; created by `start()` on the Mac's launch.
    private(set) static var shared: AppUpdate?

    private(set) var state: AppUpdateState = .none
    /// Why Update and Restart or Open … did nothing; cleared when the dot's card opens and when the state changes.
    private(set) var problem: AppUpdateProblem?
    /// The lines written for newer builds seen on disk, one per build (tests read them).
    @ObservationIgnored private(set) var sightings: [String] = []

    enum Keys {
        static let lastCheckDay = "appUpdate.lastCheckDay"
        static let lastRelease = "appUpdate.lastRelease"
        /// When the last check with no answer was made: the next waits an hour. An answer removes it (brief 197, F5).
        static let lastAttempt = "appUpdate.lastAttempt"
        /// Whom the last answered check asked (`AppUpdateSource.rawValue`), written with its day and its release
        /// (brief 197, F4): the two are believed only by a build that asks the same source.
        static let lastSource = "appUpdate.lastSource"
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
        var bundleURL: URL
        var defaults: UserDefaults
        var now: () -> Date
        var calendar: Calendar
        /// Whom the outside check asks; nil: nobody (a Debug build, a side store, a build from Xcode).
        var source: AppUpdateSource?
        /// Debug: the outside check asks this file instead, at each launch (`-appUpdateFeed`).
        var feedURL: URL?
        /// Debug: the state is this, whatever is read (`-appUpdateState`).
        var forced: AppUpdateState?
        var fetch: (URL) async -> Data?
        var cardOpen: () -> Bool
        var somethingPresented: () -> Bool
        var relaunchReopensStore: Bool
        /// Relaunches the app, calling the closure if no new instance appeared (`SyncRecovery.relaunch`).
        var relaunch: (@escaping @MainActor () -> Void) -> Void
        /// Opens the app with this bundle id; false when it is not on this Mac.
        var open: (String) -> Bool
        /// Opens a URL (the App Store's Updates page); false when the system would not.
        var openURL: (URL) -> Bool = { _ in false }
        /// The whole answer, as the live request tells it (round 3): an answer, a 404 from the host asked, or none.
        /// Nil: `fetch`'s data is an answer and its nil is none (the tests' short form).
        var outcome: ((URL) async -> AppUpdateFetchOutcome)? = nil
    }

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var release: AppRelease?
    @ObservationIgnored private var lastCheckDay: String?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var seenBuild: Int?
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var askedThisLaunch = false
    @ObservationIgnored private var watch: BundleWatch?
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
        lastCheckDay = environment.defaults.string(forKey: Keys.lastCheckDay)
        if let data = environment.defaults.data(forKey: Keys.lastRelease) {
            release = try? JSONDecoder().decode(AppRelease.self, from: data)
        }
    }

    // MARK: - Starting on the Mac

    /// Called once from `HITListApp.init` on the Mac: reads the disk, watches the bundle, listens for the app's
    /// activation and the Mac's wake. Never in a process hosting unit tests (review 1, item 9).
    static func start(environment processEnvironment: [String: String] = ProcessInfo.processInfo.environment) {
        guard shared == nil, processEnvironment["XCTestConfigurationFilePath"] == nil else { return }
        let update = AppUpdate(environment: .live)
        shared = update
        update.begin()
    }

    private func begin() {
        refresh(.launch)
        let watch = BundleWatch(bundleURL: environment.bundleURL) { [weak self] in self?.refresh(.bundleChanged) }
        watch.arm()
        self.watch = watch
        Self.log.notice("Update: watching \(watch.armedCount, privacy: .public) paths of the bundle; its folder \(watch.watchesFolder ? "too" : "not (the sandbox)", privacy: .public)")
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh(.becameActive)
                Task { await self.checkOutsideIfDue() }
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(.wake) }
        })
    }

    // MARK: - Reading

    /// Reads the bundle on disk and settles the state from it and from what the last outside check said.
    func refresh(_ moment: Moment) {
        if let forced = environment.forced {
            if state != forced { state = forced }
            return
        }
        let now = environment.now()
        let onDisk = AppUpdateRules.buildOnDisk(bundleURL: environment.bundleURL)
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
        }
    }

    /// The problem as it stands now: "close the open card" no longer, once no card or sheet is open.
    var shownProblem: AppUpdateProblem? {
        if problem == .typing, AppUpdateRules.mayRestart(cardOpen: environment.cardOpen(), presented: environment.somethingPresented()) {
            return nil
        }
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

    /// One answered check a day (a Debug feed: one check a launch), and only with somebody to ask. A check that gets no
    /// answer is silence: nothing is shown about it, what the last good check said still stands, and it asks again at a
    /// later activation, no sooner than an hour on (review 1, item 1).
    func checkOutsideIfDue() async {
        guard environment.forced == nil, let source = currentSource, !checking else { return }
        let url: URL
        if let feed = environment.feedURL {
            guard !askedThisLaunch else { return }
            url = feed
        } else {
            guard AppUpdateRules.isDue(lastCheckDay: lastCheckDay, lastAttempt: lastAttempt, now: environment.now(),
                                       calendar: environment.calendar) else { return }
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
            // An answer is the day's check, whatever it says (round 3): a release, nothing newer, nothing published.
            let day = AppUpdateRules.dayKey(environment.now(), calendar: environment.calendar)
            lastCheckDay = day
            release = said
            environment.defaults.set(day, forKey: Keys.lastCheckDay)
            environment.defaults.set(source.rawValue, forKey: Keys.lastSource)
            if let said, let encoded = try? JSONEncoder().encode(said) {
                environment.defaults.set(encoded, forKey: Keys.lastRelease)
            } else {
                environment.defaults.removeObject(forKey: Keys.lastRelease)
            }
            // The hour's wait is for attempts with no answer (brief 197, F5): an answer at 23:40 does not hold back
            // the next day's first check at 00:20.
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

    /// Update and Restart: relaunches into the build on disk. Never over a card or a sheet a person may be typing in,
    /// and never when the relaunch would not reopen this store.
    func restart() {
        guard case .ready(let build) = state else { return }
        guard AppUpdateRules.mayRestart(cardOpen: environment.cardOpen(), presented: environment.somethingPresented()) else {
            problem = .typing
            return
        }
        guard environment.relaunchReopensStore else {
            problem = .sideStore
            return
        }
        problem = nil
        Self.log.notice("Update and Restart: relaunching into \(AppInfo.label(version: build.version, build: String(build.build)), privacy: .public)")
        environment.relaunch { [weak self] in self?.problem = .failed }
    }

    /// The App Store's own Updates page; when the system will not open it, the App Store itself.
    static let appStoreUpdatesURL = URL(string: "macappstore://showUpdatesPage")!

    /// Open TestFlight (the app, by its id) or Open App Store (its Updates page, else the app); when the system then puts
    /// the build on disk, ready takes over.
    func openStore() {
        guard case .released(_, let source) = state else { return }
        if source == .appleLookup, environment.openURL(Self.appStoreUpdatesURL) {
            problem = nil
            return
        }
        let id = source == .projectFile ? AppUpdateWords.testFlightID : AppUpdateWords.appStoreID
        problem = environment.open(id) ? nil : .storeMissing(source)
    }
}

/// Why the card's button did nothing, in the card's words.
enum AppUpdateProblem: Equatable {
    case typing
    case failed
    case sideStore
    case storeMissing(AppUpdateSource)

    func sentence(version: String) -> String {
        switch self {
        case .typing: return AppUpdateWords.typing
        case .failed: return "HITList couldn't restart itself. Quit it and open it again to use \(version)."
        case .sideStore: return "This run's side store isn't reopened by a restart. Quit it and start it again from its launcher."
        case .storeMissing(let source): return source == .projectFile ? "TestFlight isn't on this Mac." : "The App Store isn't on this Mac."
        }
    }
}

/// The words of the dot, its card and the About row (brief 186), in one place.
enum AppUpdateWords {
    static let testFlightID = "com.apple.TestFlight"
    static let appStoreID = "com.apple.AppStore"
    /// True for both things that hold a restart (brief 197, review 1): a card a person types in, and an import or a
    /// read of Todoist that runs on with no card on screen.
    static let typing = "Close the open card, or let the import finish, first: HITList doesn't restart over unsaved work."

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
    /// This process: its own build, its own bundle, this store's settings, the channel's source.
    @MainActor
    static var live: AppUpdate.Environment { make() }

    /// The live environment; `relauncher` is the relaunch it uses (`SyncRecovery.relaunch`; tests pass their own).
    @MainActor
    static func make(relauncher: @escaping (String, @escaping @MainActor () -> Void) -> Void = { reason, failed in
        MainActor.assumeIsolated { SyncRecovery.relaunch(reason: reason, failed: failed) }
    }) -> AppUpdate.Environment {
        let running = AppBuild(version: AppInfo.version, build: Int(AppInfo.build) ?? 0)
        let suffix = SyncStoreGuard.validSuffix(ProcessInfo.processInfo.environment[SyncStoreGuard.suffixVariable])
        #if DEBUG
        let isDebug = true
        let arguments = ProcessInfo.processInfo.arguments
        let forced = AppUpdateRules.forcedState(arguments: arguments, running: running)
        let feed = AppUpdateRules.feedOverride(arguments: arguments)
        let feedSource: AppUpdateSource? = feed == nil ? nil : AppUpdateRules.forcedSource(arguments: arguments)
        #else
        let isDebug = false
        let forced: AppUpdateState? = nil
        let feed: URL? = nil
        let feedSource: AppUpdateSource? = nil
        #endif
        let source = feedSource ?? AppUpdateRules.source(channel: SyncEnvironment.current.channel, isDebugBuild: isDebug, storeSuffix: suffix)
        let baked = Bundle.main.object(forInfoDictionaryKey: "HITListWidgetSuffix") as? String
        return AppUpdate.Environment(
            running: running,
            bundleURL: Bundle.main.bundleURL,
            defaults: AppGroup.defaults,
            now: { Date() },
            calendar: .autoupdatingCurrent,
            source: source,
            feedURL: feed,
            forced: forced,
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
#endif
