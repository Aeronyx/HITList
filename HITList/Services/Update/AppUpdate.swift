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
///   build on the real store (`AppUpdateRules.source`). Any failure is silence. Kept: the day of the last check and
///   what it said, nothing else.
/// - Nothing is armed at rest: no timer, no poll; events only.
@MainActor
@Observable
final class AppUpdate {
    /// What the app reads; created by `start()` on the Mac's launch.
    private(set) static var shared: AppUpdate?

    private(set) var state: AppUpdateState = .none
    /// Why Update and Restart did not restart, said in the card until the next try.
    private(set) var problem: AppUpdateProblem?
    /// The lines written for newer builds seen on disk, one per build (tests read them).
    @ObservationIgnored private(set) var sightings: [String] = []

    enum Keys {
        static let lastCheckDay = "appUpdate.lastCheckDay"
        static let lastRelease = "appUpdate.lastRelease"
    }

    /// Why the state was read again: written into the sighting's line, so the supervisor learns which event saw it.
    enum Moment: String {
        case launch, becameActive = "became active", wake = "the Mac woke", bundleChanged = "the bundle changed"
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
    }

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var release: AppRelease?
    @ObservationIgnored private var lastCheckDay: String?
    @ObservationIgnored private var seenBuild: Int?
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var askedThisLaunch = false
    @ObservationIgnored private var watch: BundleWatch?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    init(environment: Environment) {
        self.environment = environment
        lastCheckDay = environment.defaults.string(forKey: Keys.lastCheckDay)
        if let data = environment.defaults.data(forKey: Keys.lastRelease) {
            release = try? JSONDecoder().decode(AppRelease.self, from: data)
        }
    }

    // MARK: - Starting on the Mac

    /// Called once from `HITListApp.init` on the Mac (not under tests): reads the disk, watches the bundle, listens for
    /// the app's activation and the Mac's wake.
    static func start() {
        guard shared == nil else { return }
        let update = AppUpdate(environment: .live)
        shared = update
        update.begin()
    }

    private func begin() {
        refresh(.launch)
        let watch = BundleWatch(bundleURL: environment.bundleURL) { [weak self] in self?.refresh(.bundleChanged) }
        watch.arm()
        self.watch = watch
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

    private var currentSource: AppUpdateSource? {
        environment.feedURL != nil ? (environment.source ?? .projectFile) : environment.source
    }

    // MARK: - Asking outside

    /// At most once a day (a Debug feed: once a launch), and only with somebody to ask. A failure is silence: what an
    /// earlier check said is forgotten, and it asks again tomorrow.
    func checkOutsideIfDue() async {
        guard environment.forced == nil, let source = currentSource, !checking else { return }
        let url: URL
        if let feed = environment.feedURL {
            guard !askedThisLaunch else { return }
            url = feed
        } else {
            guard AppUpdateRules.isDue(lastCheckDay: lastCheckDay, now: environment.now(), calendar: environment.calendar) else { return }
            url = source == .projectFile ? AppUpdateRules.projectFileURL
                : AppUpdateRules.lookupURL(bundleID: Bundle.main.bundleIdentifier ?? "com.trammells.hitlist")
        }
        checking = true
        defer { checking = false }
        askedThisLaunch = true
        let data = await environment.fetch(url)
        let said = data.flatMap { source == .projectFile ? AppUpdateRules.parseProjectFile($0) : AppUpdateRules.parseLookup($0) }
        let day = AppUpdateRules.dayKey(environment.now(), calendar: environment.calendar)
        lastCheckDay = day
        release = said
        environment.defaults.set(day, forKey: Keys.lastCheckDay)
        if let said, let encoded = try? JSONEncoder().encode(said) {
            environment.defaults.set(encoded, forKey: Keys.lastRelease)
        } else {
            environment.defaults.removeObject(forKey: Keys.lastRelease)
        }
        Self.log.notice("Update check: \(said.map { "\($0.version) (\($0.build.map(String.init) ?? "-"))" } ?? "no answer", privacy: .public)")
        refresh(.becameActive)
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

    /// Open TestFlight or Open App Store: the app itself; when the system then puts the build on disk, ready takes over.
    func openStore() {
        guard case .released(_, let source) = state else { return }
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
    static let typing = "Close the open card first: HITList doesn't restart while you're typing."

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

    /// The sentence under the title. Released is true for an outside tester whose TestFlight doesn't have it yet.
    static func detail(_ state: AppUpdateState) -> String {
        switch state {
        case .none: return ""
        case .ready: return "It's already on this Mac: restart HITList to start using it."
        case .released(_, .projectFile):
            return "TestFlight installs it by itself while HITList is closed. To have it now, update it in TestFlight; if it isn't there yet, it will be soon."
        case .released(_, .appleLookup):
            return "The App Store installs it by itself while HITList is closed. To have it now, update it in the App Store; if it isn't there yet, it will be soon."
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
    static var live: AppUpdate.Environment {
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
            calendar: .current,
            source: source,
            feedURL: feed,
            forced: forced,
            fetch: { url in
                let session = URLSession(configuration: AppUpdateRules.sessionConfiguration)
                defer { session.finishTasksAndInvalidate() }
                guard let (data, response) = try? await session.data(for: AppUpdateRules.request(for: url)) else { return nil }
                if let http = response as? HTTPURLResponse, http.statusCode != 200 { return nil }
                return data
            },
            cardOpen: { PopoutController.isAnyCardOpen },
            somethingPresented: { SyncEngineMoveFinish.isSomethingPresented },
            relaunchReopensStore: AppUpdateRules.relaunchReopensStore(storeName: ModelContainerFactory.storeName, bakedSuffix: baked),
            relaunch: { failed in SyncRecovery.relaunch(failed: failed) },
            open: { id in
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return false }
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return true
            })
    }
}
#endif
