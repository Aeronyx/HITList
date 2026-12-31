import Foundation

/// A build of HITList: its version ("0.9.21") and build number (36), as its Info.plist says.
struct AppBuild: Equatable, Codable, Sendable {
    var version: String
    var build: Int
}

/// What the outside check said: a version that is out. The project's file always has a build and a time; Apple's
/// lookup has a version and, usually, a time.
struct AppRelease: Equatable, Codable, Sendable {
    var version: String
    var build: Int?
    var released: Date?
    /// HITList's number in the store, where the answer names it: the store then opens at HITList.
    var appID: Int?
}

/// Whom the outside check asks: the project's own file (a TestFlight build) or Apple's lookup (an App Store build).
enum AppUpdateSource: String, Equatable, Codable, Sendable {
    case projectFile
    case appleLookup
}

/// What the request got (round 3): an answer (a 200 from the host asked, within the cap), "not found" from the host
/// asked (nothing published), or no answer at all (no connection, a timeout, a 5xx, a redirect elsewhere).
enum AppUpdateFetchOutcome: Equatable, Sendable {
    case answer(Data)
    case notFound
    case noAnswer
}

/// What a check found: an answer (whatever it says, a release or nothing), or none.
enum AppUpdateCheckResult: Equatable, Sendable {
    case answered(AppRelease?)
    case noAnswer
}

/// The three states of brief 186. Ready wins over released.
enum AppUpdateState: Equatable, Sendable {
    case none
    /// A newer version is out and not on this device yet.
    case released(AppRelease, AppUpdateSource)
    /// A newer build is on disk, in the bundle this process was started from: a restart uses it. The Mac alone.
    case ready(AppBuild)

    var isNone: Bool { self == .none }
}

/// The rules, pure (`AppUpdateTests`): brief 186's for the Mac, and since round 45 the same for the iPhone and iPad, where iOS puts an
/// update in the closed app's place: there only a release can be learned of.
///
/// What is true on a Mac (the brief's findings, 2026-12-01): only the system installs HITList, and it swaps the bundle
/// only once HITList has quit (or, for an automatic update, when it is in the background and can be quit and relaunched
/// by the system). So the bundle on disk is newer than the running build mostly when something else put it there.
/// From outside the app can learn only that a newer version has been released, which is not "on this Mac".
enum AppUpdateRules {
    /// The project's own file, written by `scripts/release.sh` into `docs/` and published by GitHub Pages:
    /// `{"version": "0.9.21", "build": 36, "released": "2026-12-02T03:10:00Z"}`.
    static let projectFileURL = URL(string: "https://aeronyx.github.io/HITList/version.json")!

    /// Apple's lookup, for an App Store build: which version is on the store.
    /// The iPhone and the Mac apps share one bundle id and one App Store record: without the Mac's entity the lookup
    /// answers with the iPhone listing (review 1, item 2). No country: the US store.
    static func lookupURL(bundleID: String) -> URL {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "bundleId", value: bundleID), URLQueryItem(name: "entity", value: listing.entity)]
        return components.url!
    }

    /// What the lookup calls this device's app, asked and answered.
    #if os(macOS)
    static let listing = (entity: "macSoftware", kind: "mac-software")
    #else
    static let listing = (entity: "software", kind: "software")
    #endif

    /// A release younger than this is not believed yet: a build reaches TestFlight some minutes after `release.sh`.
    static let settle: TimeInterval = 30 * 60
    /// The outside check gives up after this long, and says nothing.
    static let timeout: TimeInterval = 10
    /// An answer holds this long before the next question (round 45; it was the day until then).
    static let checkEvery: TimeInterval = 4 * 60 * 60
    /// After a check that got no answer, the next may ask no sooner than this (review 1, item 1).
    static let retryAfterFailure: TimeInterval = 60 * 60
    /// The most of an answer that is read: the file is under 100 bytes, the lookup a few kilobytes.
    static let maxBody = 64 * 1024

    // MARK: - Newer

    /// A build on disk is newer only by its build number (the version can stay the same across builds).
    /// Newer is the version first (by its numbers), then the build: a build count that starts again (at 1.0, say) still
    /// counts, and a lower version is never newer whatever its build (review 1, item 10).
    static func isNewer(_ disk: AppBuild?, than running: AppBuild) -> Bool {
        guard let disk else { return false }
        return isNewer(version: disk.version, build: disk.build, than: running)
    }

    static func isNewer(version: String, build: Int?, than running: AppBuild) -> Bool {
        switch compare(version, running.version) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        case .orderedSame: return (build ?? Int.min) > running.build
        }
    }

    /// "0.9.22" against "0.9.21", number by number; a missing number is 0.
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.split(separator: ".").map { Int($0) ?? 0 }
        let right = b.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// Whether what the outside check said counts as newer at `now`: the project's file by its version and then its
    /// build, the store by a higher version; and in both, only once it has been out for thirty minutes (a time to come is
    /// not believed; the project's file always says when).
    static func counts(_ release: AppRelease, source: AppUpdateSource, running: AppBuild, now: Date) -> Bool {
        switch source {
        case .projectFile:
            guard isNewer(version: release.version, build: release.build, than: running), let released = release.released else { return false }
            return now.timeIntervalSince(released) >= settle
        case .appleLookup:
            guard compare(release.version, running.version) == .orderedDescending else { return false }
            guard let released = release.released else { return true }
            return now.timeIntervalSince(released) >= settle
        }
    }

    /// Ready (a newer build on disk) wins; then released (a newer version out that counts); otherwise nothing.
    static func state(running: AppBuild, onDisk: AppBuild?, release: AppRelease?, source: AppUpdateSource?, now: Date) -> AppUpdateState {
        if let onDisk, isNewer(onDisk, than: running) { return .ready(onDisk) }
        if let release, let source, counts(release, source: source, running: running, now: now) { return .released(release, source) }
        return .none
    }

    // MARK: - Whom to ask, and when

    /// A TestFlight build asks the project's file, an App Store build Apple's lookup (the receipt decides which:
    /// `SyncEnvironment.channel`; a Mac TestFlight receipt is `_MASReceipt/receipt` holding "ProductionSandbox", not a
    /// file named `sandboxReceipt` as on iOS). A Debug build, a build run from Xcode, and any build on a store with a
    /// suffix never ask.
    static func source(channel: SyncEnvironment.Channel, isDebugBuild: Bool, storeSuffix: String?) -> AppUpdateSource? {
        guard !isDebugBuild, storeSuffix?.isEmpty ?? true else { return nil }
        switch channel {
        case .testFlight: return .projectFile
        case .appStore: return .appleLookup
        case .debug, .xcode, .unknown: return nil
        }
    }

    /// Four hours after the last answer (`lastCheck`), and an hour after a check that got none (`lastAttempt`, kept only until an
    /// answer). A clock set back does not wait.
    static func isDue(lastCheck: Date?, lastAttempt: Date? = nil, now: Date) -> Bool {
        func holds(_ last: Date?, for wait: TimeInterval) -> Bool {
            last.map { now >= $0 && now.timeIntervalSince($0) < wait } ?? false
        }
        return !holds(lastCheck, for: checkEvery) && !holds(lastAttempt, for: retryAfterFailure)
    }

    /// Whether an answer may be read: a 200 from the host that was asked (after any redirect), not longer than
    /// `maxBody` by its own account. A file URL (the Debug feed) is read as it is.
    static func accepts(_ response: URLResponse, asked: URL) -> Bool {
        guard let http = response as? HTTPURLResponse else { return asked.isFileURL }
        guard http.statusCode == 200, http.url?.host?.lowercased() == asked.host?.lowercased() else { return false }
        return http.expectedContentLength <= Int64(maxBody)
    }

    /// A 404 from the host that was asked: the project's file is not published (yet). An answer, not a failure.
    static func isNotFound(_ response: URLResponse, asked: URL) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 404 && http.url?.host?.lowercased() == asked.host?.lowercased()
    }

    /// What the check found (round 3). The project's file that parses is an answer whatever it names; a page that is not
    /// the file (a captive portal's) is none. Apple's lookup that reads as a lookup is an answer, with or without our
    /// Mac listing. A 404 from the host asked is "nothing published".
    static func interpret(_ outcome: AppUpdateFetchOutcome, source: AppUpdateSource, bundleID: String) -> AppUpdateCheckResult {
        switch outcome {
        case .noAnswer:
            return .noAnswer
        case .notFound:
            return .answered(nil)
        case .answer(let data):
            switch source {
            case .projectFile:
                return parseProjectFile(data).map { .answered($0) } ?? .noAnswer
            case .appleLookup:
                guard (try? JSONDecoder().decode(Lookup.self, from: data)) != nil else { return .noAnswer }
                return .answered(parseLookup(data, bundleID: bundleID))
            }
        }
    }

    /// A redirect is followed only to the same host, over the same scheme.
    static func redirectAllowed(from asked: URL, to next: URL) -> Bool {
        next.host?.lowercased() == asked.host?.lowercased() && next.scheme?.lowercased() == asked.scheme?.lowercased()
    }

    // MARK: - The request

    /// The headers the request sets, and the only ones it sets (brief 197, F6): every device sends the same.
    static let headers = ["User-Agent": "HITList", "Accept-Language": "en"]

    /// A plain GET: no cookies, no cache, no body, nothing but the request itself, and a short timeout.
    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        // User-Agent: the system's default names the app, its build and the device's Darwin; the plain name is enough.
        // Accept-Language: left unset, the system adds the person's own list of languages; a fixed one says nothing
        // about them (the privacy page: the request "carries nothing about you"). The system still adds its Accept and
        // Accept-Encoding, which are the same on every device.
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        return request
    }

    static var sessionConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        return configuration
    }

    // MARK: - Formats

    private struct ProjectFile: Decodable {
        var version: String
        var build: Int
        var released: String
        /// HITList's number in App Store Connect, should the release script ever write it.
        var app: Int?

        private enum Keys: String, CodingKey { case version, build, released, app }

        /// The build is a number; a number written as text ("36") is taken too, so a quoting slip in the release script
        /// does not silence everybody's dot.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            version = try container.decode(String.self, forKey: .version)
            released = try container.decode(String.self, forKey: .released)
            app = try? container.decode(Int.self, forKey: .app)
            if let number = try? container.decode(Int.self, forKey: .build) {
                build = number
            } else if let text = try? container.decode(String.self, forKey: .build), let number = Int(text) {
                build = number
            } else {
                throw DecodingError.dataCorruptedError(forKey: .build, in: container, debugDescription: "no build number")
            }
        }
    }

    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    /// The project's file; nil for anything else (a 404 page, a file missing a field).
    static func parseProjectFile(_ data: Data) -> AppRelease? {
        guard let file = try? JSONDecoder().decode(ProjectFile.self, from: data),
              !file.version.isEmpty, let released = date(file.released) else { return nil }
        return AppRelease(version: file.version, build: file.build, released: released, appID: file.app)
    }

    private struct Lookup: Decodable {
        struct Result: Decodable {
            var version: String
            var kind: String?
            var bundleId: String?
            var currentVersionReleaseDate: String?
            var trackId: Int?
        }
        var results: [Result]
    }

    /// Apple's lookup: the version of our listing for this device (`listing`, our bundle id) and when it was released;
    /// nil when the store has none (an iPhone listing is never taken for the Mac's, nor the Mac's for the iPhone's).
    static func parseLookup(_ data: Data, bundleID: String) -> AppRelease? {
        guard let lookup = try? JSONDecoder().decode(Lookup.self, from: data),
              let ours = lookup.results.first(where: { $0.kind == listing.kind && $0.bundleId == bundleID }),
              !ours.version.isEmpty else { return nil }
        return AppRelease(version: ours.version, build: nil, released: date(ours.currentVersionReleaseDate), appID: ours.trackId)
    }

    // MARK: - The store

    #if os(iOS)
    /// TestFlight or the App Store: at HITList where the answer named it (`AppRelease.appID`), else as the person left it.
    static func storeURL(_ source: AppUpdateSource, appID: Int?) -> URL {
        switch (source, appID) {
        case (.projectFile, let id?): URL(string: "itms-beta://beta.itunes.apple.com/v1/app/\(id)")!
        case (.projectFile, nil): URL(string: "itms-beta://")!
        case (.appleLookup, let id?): URL(string: "itms-apps://apps.apple.com/app/id\(id)")!
        case (.appleLookup, nil): URL(string: "itms-apps://")!
        }
    }
    #endif

    #if os(macOS)
    /// Whether a person may be typing in a card: a quick-add, task or shared task's card (`PopoutController`) or an
    /// inline card that says so (`OpenInlineCards`: the Flipboard's switch and Switchboard cards).
    @MainActor
    static var anyCardOpen: Bool { PopoutController.isAnyCardOpen || OpenInlineCards.isAnyOpen }

    // MARK: - The bundle on disk

    /// The build in the Info.plist on disk, read afresh (`Bundle` caches its dictionary for the life of the process).
    static func buildOnDisk(bundleURL: URL) -> AppBuild? {
        let url = bundleURL.appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["CFBundleShortVersionString"] as? String,
              let buildText = plist["CFBundleVersion"] as? String, let build = Int(buildText) else { return nil }
        return AppBuild(version: version, build: build)
    }

    // MARK: - Restarting

    /// The app never ends or relaunches itself under something a person may be typing in (`PopoutController`).
    static func mayRestart(cardOpen: Bool, presented: Bool) -> Bool { !cardOpen && !presented }

    /// Whether a relaunch through the system opens this store again: the real store, a Development build's own, or the
    /// side store a Debug build was made with (`HITLIST_WIDGET_SUFFIX`, `WidgetDebug`). A side store named by its
    /// launcher's environment is not: the system drops the environment, and the restart would open another store.
    static func relaunchReopensStore(storeName: String, bakedSuffix: String?) -> Bool {
        if storeName == ModelContainerFactory.mainStoreName { return true }
        if storeName == ModelContainerFactory.storeName(suffix: SyncStoreGuard.developmentSuffix) { return true }
        if let baked = SyncStoreGuard.validSuffix(bakedSuffix), storeName == ModelContainerFactory.storeName(suffix: baked) { return true }
        return false
    }
    #endif

    // MARK: - Debug: looking at it without an update

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// `-appUpdateState ready|released` with `-appUpdateVersion 0.9.22` (default 0.9.22) and `-appUpdateSource
    /// testflight|appstore` (default testflight): the state shown, a build above the running one.
    static func forcedState(arguments: [String], running: AppBuild) -> AppUpdateState? {
        guard let kind = value(after: "-appUpdateState", in: arguments) else { return nil }
        let version = value(after: "-appUpdateVersion", in: arguments) ?? "0.9.22"
        let source = forcedSource(arguments: arguments)
        switch kind {
        case "ready": return .ready(AppBuild(version: version, build: running.build + 1))
        case "released": return .released(AppRelease(version: version, build: running.build + 1, released: .distantPast), source)
        default: return nil
        }
    }

    /// `-appUpdateSource appstore` asks (or shows) as an App Store build would; otherwise as a TestFlight build.
    static func forcedSource(arguments: [String]) -> AppUpdateSource {
        value(after: "-appUpdateSource", in: arguments)?.lowercased() == "appstore" ? .appleLookup : .projectFile
    }

    /// `-appUpdateFeed <url>`: the outside check asks this instead, only a file on this Mac (a `file:` URL, or one served
    /// from 127.0.0.1 or localhost), never a place on the internet.
    static func feedOverride(arguments: [String]) -> URL? {
        guard let text = value(after: "-appUpdateFeed", in: arguments), let url = URL(string: text) else { return nil }
        if url.isFileURL { return url }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), host == "127.0.0.1" || host == "localhost" else { return nil }
        return url
    }
}
