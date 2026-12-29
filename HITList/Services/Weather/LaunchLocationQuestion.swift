import Foundation

/// Whether HITList asks for the location now, by itself (brief 83; brief 209 moved its moment): once, and again only
/// when the device holds no answer (round 44), so the companion keeps local time and dresses for the weather. Pure, so
/// every case is a test; `CompanionWeather` gathers the situation and does what this says.
///
/// **Its moment** (brief 209, George 2026-12-02: "Location indeed should be asked after the first task or at least
/// after a moment"). Never at a first launch with nothing in it: a new person meets the app, and the companion, before
/// anything is asked.
/// - An empty store waits for its first task (`.waitForTask`): nothing is looked at again until a task is saved here or
///   arrives from iCloud.
/// - A task added on this device: asked `afterATask` after the screen is clear again (the card closed, the keyboard
///   down), in front.
/// - A store that already holds tasks (an update, a second device, tasks that arrived from iCloud): asked once the
///   lists have been up `afterTheLists`, clear and in front, never in the first seconds.
/// - Never while something covers the screen (a card, a sheet, a popover tip, an alert, the keyboard), or behind
///   another app: the quiet time starts again when it is clear.
///
/// The rest is brief 83's:
/// - Never in a test host, a UI test, a screenshot run (`-seedDemoData`, `-seedDemoSky`, `-seedDemoWeatherAccess`) or
///   a Debug build, unless that Debug build was launched with `-askLocationAtLaunch YES` (a session's own simulator),
///   or `-askLocationAtLaunch dryrun`: the moment comes as it would, and an alert of the app's own says so in place of
///   the system's question (`dryRun`; for a UI test, and for the supervisor on the Mac, where no session ever meets a
///   system dialog).
/// - Never with Companions off (nobody needs the sky) or with Weather switched off. A permission already answered
///   without the flag is taken as the answer (`.answered`), with no prompt.
/// - **Once it has asked** (or the switch has), never again for an answer, whichever it was. But a device can hold no
///   answer: the question was left standing, iOS's Allow Once ran out, or the permission was lost, as on George's Mac
///   in round 44, where nothing then asked again and nothing said so. That one is asked once more, at the same moment,
///   at most every `askAgainAfter`.
enum LaunchLocationQuestion {
    /// The launch argument that lets a Debug build ask by itself (the name is older than the moment).
    static let argument = "-askLocationAtLaunch"
    /// Its value for the dry run: the moment without the system's question.
    static let dryRunValue = "dryrun"
    /// Runs that never ask, whatever the build: screenshots, demos and the UI tests that use them.
    static let quietArguments = ["-seedDemoData", "-seedDemoSky", "-seedDemoWeatherAccess"]

    /// How long the screen stays clear, in front, after a task was added here, before the question.
    static let afterATask: TimeInterval = 3
    /// How long the lists stay up, clear and in front, before the question on a store that already holds tasks.
    static let afterTheLists: TimeInterval = 10
    /// How long after a question that left no answer the next may come by itself.
    static let askAgainAfter: TimeInterval = 30 * 24 * 60 * 60

    enum Build: Equatable {
        case debug, release

        static var current: Build {
            #if DEBUG
            .debug
            #else
            .release
            #endif
        }
    }

    enum Decision: Equatable {
        /// Ask now.
        case ask
        /// Not yet: look again in a moment (the app is behind, something covers the screen, or the quiet moment has
        /// not lasted long enough).
        case later
        /// The store holds no task: look again only once one is added here or arrives.
        case waitForTask
        /// Not in this run.
        case never
        /// Nothing to ask: the permission is already answered (the asked flag was lost with the defaults, say), so
        /// it is taken as the answer.
        case answered
    }

    /// What a run is, fixed at launch: the build, its arguments, whether it hosts the unit tests.
    struct Run: Equatable {
        var build: Build
        var arguments: [String]
        var isTestHost: Bool

        static var current: Run {
            Run(build: .current, arguments: CommandLine.arguments, isTestHost: LaunchLocationQuestion.isTestHost)
        }
    }

    struct Situation: Equatable {
        var build: Build
        var arguments: [String]
        /// The app is the host of the unit tests.
        var isTestHost: Bool
        /// Settings → Extras → Companions.
        var companionsOn: Bool
        /// Settings → Extras → Weather (on unless someone switched it off).
        var weatherOn: Bool
        /// The system's question may already have been shown (by the switch in 0.9.2, or by this at a launch).
        var asked: Bool
        /// When it was last shown; nil when it never was, or was before round 44 kept the day.
        var askedAt: Date? = nil
        var now: Date = .now
        /// The store holds at least one task, open or done.
        var holdsTasks: Bool = false
        /// A task was added on this device in this run (not one that arrived from iCloud).
        var addedTaskHere: Bool = false
        /// The app is in front, its screen up.
        var isInFront: Bool
        /// Nothing over the screen: no sheet, popover, alert, card or keyboard.
        var isScreenClear: Bool
        /// How long the app has been in front with nothing over its screen, since it last came forward, was last
        /// covered, or last received a task.
        var quietFor: TimeInterval = 0
    }

    /// How long the screen must have been quiet before the question.
    static func moment(addedTaskHere: Bool) -> TimeInterval {
        addedTaskHere ? afterATask : afterTheLists
    }

    /// Whether a question that left no answer is long enough ago (a clock that was a year ahead that day counts too).
    static func mayAskAgain(askedAt: Date?, now: Date) -> Bool {
        guard let askedAt else { return true }
        return abs(now.timeIntervalSince(askedAt)) >= askAgainAfter
    }

    /// The decision. `access` reads the permission (no prompt). A run that has never asked reads it only once
    /// everything else says yes, so one that never asks never touches Core Location; one that has asked reads it
    /// whenever it comes to the front anyway, and settles here at its first look.
    static func decide(_ situation: Situation, access: () -> WeatherAccess) -> Decision {
        if situation.isTestHost { return .never }
        if quietArguments.contains(where: situation.arguments.contains) { return .never }
        if situation.build == .debug && !optedIn(situation.arguments) { return .never }
        guard situation.companionsOn, situation.weatherOn else { return .never }
        if situation.asked {
            guard mayAskAgain(askedAt: situation.askedAt, now: situation.now), access() == .notDetermined else { return .never }
        }
        guard situation.holdsTasks else { return .waitForTask }
        guard situation.isInFront, situation.isScreenClear else { return .later }
        guard situation.quietFor >= moment(addedTaskHere: situation.addedTaskHere) else { return .later }
        guard access() == .notDetermined else { return .answered }
        return .ask
    }

    /// `-askLocationAtLaunch YES` (or `true`, `1`, or `dryrun`).
    static func optedIn(_ arguments: [String]) -> Bool {
        guard let value = value(arguments) else { return false }
        return ["YES", "yes", "true", "1", dryRunValue].contains(value)
    }

    /// `-askLocationAtLaunch dryrun` in a Debug build: the moment comes, and the app's own alert stands in for the
    /// system's question. A Release build never dry-runs.
    static func dryRun(_ run: Run) -> Bool {
        run.build == .debug && value(run.arguments) == dryRunValue
    }

    private static func value(_ arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: argument) else { return nil }
        let next = arguments.index(after: index)
        guard next < arguments.endIndex else { return nil }
        return arguments[next]
    }

    /// The app hosts the unit tests (they never reach `CompanionWeather.start()`, and this says so again).
    static var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
