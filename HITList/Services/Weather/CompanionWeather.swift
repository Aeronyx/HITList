import Foundation
import CoreLocation
import Observation
import OSLog
import SwiftData
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The sky and the local time for the companions (briefs 80, 83): what the weather is doing roughly where the person
/// is and which time zone that place is in, told to `CompanionSkySource` and to nothing else. No forecast, no
/// temperature, no place or weather on screen; tasks, reminders and lists never read the zone (they follow the
/// device's).
///
/// - **On by default, asked once** (brief 83). Settings → Extras → Weather is on for everyone who never switched it
///   off (a key never written reads on). The system's question (location while in use, reduced accuracy) comes once
///   (`LaunchLocationQuestion`: since brief 209 a moment after the first task, never on an empty first screen), or
///   from the switch for someone who refused and switches it on again. Off, never asked, refused or restricted, or
///   with Companions off: the sky is `unknown` and the app makes no location or weather call. Until the question has
///   been asked, Core Location is never touched (the location source is made lazily); after that, Settings reads the
///   permission (no prompt, no fix) to say why it is off. A Debug build on a Mac never touches it at all
///   (`CoreLocationSource.mayBeMade`).
/// - **A device that holds no answer** (round 44). Asked before, and the permission reads "not determined": the
///   question was left standing, or the system has lost the answer, as George's Mac had. It is asked once more by
///   itself, at most every thirty days, and Settings offers it (`allowLocation`). A refusal is never asked again.
/// - **It says where it stands** (`standing`): in Settings, and in the log, one kept line whenever that changes.
/// - **Cheap.** One reduced-accuracy fix, one current-conditions request and one reverse geocode (for the zone) when
///   the app comes to the front and the last look that brought a sky is an hour old (`lookedAt`); while it stays in
///   front, again as that look turns an hour old (`untilTheNextLook`). Never in the background, never while hidden. The
///   last sky and zone are kept in memory only; an observation older than three hours is `unknown` (one that comes so
///   from Apple is no answer), and a zone older than three hours is nil.
/// - **Fail quiet.** No capability, no network, a WeatherKit error, no fix: the sky is `unknown` (or keeps an
///   observation still under three hours old), one line in the unified log (category `weather`), no alert, and no
///   retry until the app next comes forward.
///
/// The location goes from Core Location into WeatherKit's request and Apple's geocoder and is dropped: it is never
/// stored, synced, logged or sent anywhere else.
@MainActor
@Observable
final class CompanionWeather {
    static let shared = CompanionWeather.makeShared()

    /// A sky looked up this recently is not asked for again.
    static let refreshAfter: TimeInterval = 60 * 60
    /// An observation this old is no longer the sky.
    static let staleAfter: TimeInterval = 3 * 60 * 60

    nonisolated static let log = Logger(subsystem: "com.trammells.hitlist", category: "weather")

    @ObservationIgnored private let makeLocation: () -> any WeatherLocationSource
    @ObservationIgnored private let makeWeather: () -> any WeatherConditionSource
    @ObservationIgnored private let makeZone: () -> any WeatherZoneSource
    @ObservationIgnored private var zoneSource: (any WeatherZoneSource)?
    @ObservationIgnored private var locationSource: (any WeatherLocationSource)?
    @ObservationIgnored private var weatherSource: (any WeatherConditionSource)?
    @ObservationIgnored private let skySource: CompanionSkySource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let sleep: @MainActor (TimeInterval) async -> Void
    @ObservationIgnored private var started = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The save and import watchers, for the question only: removed once it is settled (`settleQuestion`).
    @ObservationIgnored private var taskObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var hourly: Task<Void, Never>?
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored private let askedForTheRun: Bool
    @ObservationIgnored private let run: LaunchLocationQuestion.Run
    @ObservationIgnored private let screen: @MainActor () -> (inFront: Bool, clear: Bool)
    @ObservationIgnored private var question: Task<Void, Never>?
    /// Which look is current, so a look cancelled by the app going away never clears the next one's place.
    @ObservationIgnored private var questionLook = UUID()
    /// The question is settled for this run (asked, or not to be asked).
    @ObservationIgnored private var questionSettled = false
    /// Whether the store holds any task (brief 209): the question waits for the first one. Nil reads no.
    @ObservationIgnored private var holdsTasks: (@MainActor () -> Bool)?
    /// `holdsTasks` has said yes once in this run.
    @ObservationIgnored private var heldATask = false
    /// A task was added on this device in this run, while the app was in front (brief 209).
    @ObservationIgnored private(set) var addedTaskHere = false
    /// Since when the app has been in front with nothing over its screen and no task arriving; nil while covered.
    @ObservationIgnored private var quietSince: Date?
    /// The app has come to the front in this run: a task saved before that (a seed, a Shortcut in the background) was
    /// not added by a person looking at the screen.
    @ObservationIgnored private var hasBeenActive = false
    /// The app's own alert in place of the system's question (`-askLocationAtLaunch dryrun`, Debug).
    @ObservationIgnored private let dryRunAlert: @MainActor () -> Void

    /// While the question waits for its moment, it looks this often.
    static let questionRetry: Duration = .milliseconds(1000)

    /// The setting (`Preferences.companionWeather`): on unless someone switched it off.
    private(set) var isOn: Bool
    /// The permission as last read; `.notDetermined` until the person has switched Weather on once.
    private(set) var access: WeatherAccess = .notDetermined
    /// The system's question may have been shown on this device (`Preferences.companionWeatherAsked`).
    private var asked: Bool
    /// The last look brought no weather (no fix, no word from Apple Weather, or one already over three hours old).
    private(set) var lastLookFailed = false
    /// How often the switch was thrown, so an answer that comes a minute later never undoes a newer choice.
    @ObservationIgnored private var throwsOfTheSwitch = 0
    /// What the log was last told (`tell`).
    @ObservationIgnored private var told: WeatherStanding?
    /// Apple's attribution, once asked for (Settings, while on).
    private(set) var credit: WeatherCredit?
    /// The last observation's sky and time, in memory only.
    private(set) var sky: CompanionSky = .unknown
    private(set) var observedAt: Date?
    /// When the look that brought it began; nil with it. The hour is counted from here, not from the observation's own
    /// date, which is that of the answer: seconds later, or as much older as Apple's conditions are.
    @ObservationIgnored private var lookedAt: Date?
    /// The time zone of the last fix's place, in memory only; nil when unknown. `zoneAt` is when it was found.
    private(set) var zone: TimeZone?
    @ObservationIgnored private var zoneAt: Date?
    /// Location fixes and weather requests made this run (the tests count them).
    private(set) var fixes = 0
    private(set) var requests = 0
    private(set) var geocodes = 0

    /// - Parameters:
    ///   - location, weather, zone: made on first use only, so a run with Weather off never creates any.
    ///   - sleep: how the hour passes while the app stays in front (seconds).
    ///   - onForTheRun: on whatever the setting says, without saving it (the demo, `-seedDemoSky`).
    ///   - offForTheRun: off whatever the setting says, without saving it (the refused demo, as after a refusal).
    ///   - askedForTheRun: as if the person had been asked (the demo, which has no prompt).
    ///   - launch, screen: the run and what is on screen, for the question (`LaunchLocationQuestion`).
    ///   - holdsTasks: whether the store holds a task (`start(holdsTasks:)` gives the app's).
    ///   - dryRunAlert: what stands in for the system's question under `-askLocationAtLaunch dryrun`.
    init(location: @escaping () -> any WeatherLocationSource,
         weather: @escaping () -> any WeatherConditionSource,
         zone: @escaping () -> any WeatherZoneSource,
         sky: CompanionSkySource,
         defaults: UserDefaults = AppGroup.defaults,
         now: @escaping () -> Date = Date.init,
         sleep: @escaping @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         onForTheRun: Bool = false,
         offForTheRun: Bool = false,
         askedForTheRun: Bool = false,
         launch: LaunchLocationQuestion.Run = .current,
         screen: @escaping @MainActor () -> (inFront: Bool, clear: Bool) = { @MainActor in
             (LaunchScreenProbe.isInFront(), LaunchScreenProbe.isScreenClear())
         },
         holdsTasks: (@MainActor () -> Bool)? = nil,
         dryRunAlert: @escaping @MainActor () -> Void = { @MainActor in LaunchScreenProbe.showDryRunAlert() }) {
        makeLocation = location
        makeWeather = weather
        makeZone = zone
        skySource = sky
        self.defaults = defaults
        clock = now
        self.sleep = sleep
        let stored = defaults.object(forKey: Preferences.companionWeather) as? Bool ?? Preferences.companionWeatherDefault
        isOn = onForTheRun || (!offForTheRun && stored)
        self.askedForTheRun = onForTheRun || offForTheRun || askedForTheRun
        asked = defaults.bool(forKey: Preferences.companionWeatherAsked)
        run = launch
        self.screen = screen
        self.holdsTasks = holdsTasks
        self.dryRunAlert = dryRunAlert
    }

    /// Showing the weather: switched on and allowed.
    var isShowing: Bool { isOn && access == .allowed }

    /// Companions themselves (Settings → Extras → Companions, on by default): with them off nobody needs the sky.
    var companionsOn: Bool { defaults.object(forKey: Preferences.companions) as? Bool ?? true }

    /// Whether the system's question may have been shown here: by the switch, or at a launch.
    var hasAsked: Bool { askedForTheRun || asked }

    /// Where the weather stands: that there is some, or why there is none (Settings and the log).
    var standing: WeatherStanding {
        guard companionsOn else { return .companionsOff }
        switch access {
        case .denied: return .refused
        case .restricted: return .restricted
        case .notDetermined, .allowed: break
        }
        guard isOn else { return .switchedOff }
        guard hasAsked else { return .notAsked }
        guard access == .allowed else { return .noAnswer }
        if observedAt != nil { return .showing }
        return lastLookFailed ? .noReply : .looking
    }

    /// Tells the log where the weather stands, when that is somewhere new. Kept (`notice`): on George's Mac it took a
    /// reading of the system's own log to learn why there was none.
    private func tell() {
        let now = standing
        guard now != told, let line = now.logLine else { return }
        told = now
        Self.log.notice("\(line, privacy: .public)")
    }

    private var location: any WeatherLocationSource {
        if let locationSource { return locationSource }
        let made = makeLocation()
        made.accessChanged = { [weak self] in self?.accessChanged() }
        locationSource = made
        return made
    }

    private var weather: any WeatherConditionSource {
        if let weatherSource { return weatherSource }
        let made = makeWeather()
        weatherSource = made
        return made
    }

    private var zones: any WeatherZoneSource {
        if let zoneSource { return zoneSource }
        let made = makeZone()
        zoneSource = made
        return made
    }

    // MARK: - Triggers

    /// Once, at launch: listens for the app coming to the front and going away, and (brief 209) for tasks saved here
    /// or arriving from iCloud, which the question waits for. Makes no call by itself.
    func start(holdsTasks: (@MainActor () -> Bool)? = nil) {
        guard !started else { return }
        started = true
        if let holdsTasks { self.holdsTasks = holdsTasks }
        #if os(iOS)
        let active = UIApplication.didBecomeActiveNotification
        let inactive = UIApplication.willResignActiveNotification
        #else
        let active = NSApplication.didBecomeActiveNotification
        let inactive = NSApplication.didResignActiveNotification
        #endif
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: active, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        observers.append(center.addObserver(forName: inactive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resignedActive() }
        })
        // The demo has no location or network to wait for: its sky shows at once, even in a window opened behind
        // others (`open -g`) for screenshots. A real run waits for the app to come forward.
        if askedForTheRun { Task { await cameForward() } }
        // On the posting thread (no queue), so the saving context's author is still the one it saved with: the
        // engine's saves bring tasks from iCloud, a person's add them here. Both go once the question is settled.
        guard !questionSettled else { return }
        taskObservers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] note in
            guard HITTips.insertsTask(note) else { return }
            let byEngine = Self.isEnginesSave(note)
            // At once on the main thread (a save during launch is then still before the app came forward).
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.tasksArrived(addedHere: !byEngine) }
            } else {
                Task { @MainActor in self?.tasksArrived(addedHere: !byEngine) }
            }
        })
        taskObservers.append(center.addObserver(forName: .cloudKitImportSucceeded, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tasksArrived(addedHere: false) }
        })
    }

    /// Watching saves and imports for the question's moment (review 7 of brief 209: not after it is settled).
    var isWatchingForTasks: Bool { !taskObservers.isEmpty }

    /// The question is settled for this run: nothing more to look for, and the save and import watchers go.
    private func settleQuestion() {
        questionSettled = true
        guard !taskObservers.isEmpty else { return }
        taskObservers.forEach(NotificationCenter.default.removeObserver)
        taskObservers = []
    }

    /// The app came to the front (internal for the tests).
    func becameActive() {
        hasBeenActive = true
        quietSince = nil
        Task { await cameForward() }
        lookForTheMoment()
        // While the app stays in front (a Mac can for a whole day), the same rule as each look turns an hour old.
        hourly?.cancel()
        hourly = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard let wait = self?.untilTheNextLook() else { return }
                await sleep(wait)
                guard !Task.isCancelled else { return }
                await self?.cameForward()
            }
        }
    }

    /// How long an app that stays in front waits before it looks at the sky again: until the last look is an hour old,
    /// and a second more, so it never wakes just short of the hour and finds nothing to do. (Counted from the app coming
    /// to the front, it did, and rain could take two hours to show.) An hour where no look has brought a sky, or the
    /// one due now is on its way.
    private func untilTheNextLook() -> TimeInterval {
        guard let lookedAt else { return Self.refreshAfter }
        let left = Self.refreshAfter - clock().timeIntervalSince(lookedAt)
        return left > 0 ? min(left, Self.refreshAfter) + 1 : Self.refreshAfter
    }

    private func resignedActive() {
        hourly?.cancel()
        hourly = nil
        question?.cancel()
        question = nil
        quietSince = nil
    }

    // MARK: - The question, after the first task (briefs 83, 209)

    /// A task was saved here or arrived from iCloud: the lists change, so the quiet moment starts again, and a
    /// question that waited for the first task looks again. `addedHere` (a person's save, once the app has been in
    /// front) asks sooner than tasks that arrived (`LaunchLocationQuestion.moment`).
    func tasksArrived(addedHere: Bool) {
        guard !questionSettled else { return }
        if addedHere, hasBeenActive || !started { addedTaskHere = true }
        quietSince = nil
        // Only while in front: behind another app (a Mac's window in the background), coming forward looks again.
        if started, hasBeenActive, screen().inFront { lookForTheMoment() }
    }

    /// The app is in front: look for the question's moment every `questionRetry` while `LaunchLocationQuestion` says
    /// `.later`. Waiting for a first task, settled, or the app going away stops looking (a task, or the app coming
    /// back, looks again).
    private func lookForTheMoment() {
        guard !questionSettled, question == nil else { return }
        let look = UUID()
        questionLook = look
        question = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.questionRetry)
                guard !Task.isCancelled, let self else { return }
                let decision = await self.considerAskingAtLaunch()
                guard decision == .later else { break }
            }
            guard let self, self.questionLook == look else { return }
            self.question = nil
        }
    }

    /// Looks once: asks now if everything says so (and then starts the weather, or switches it off if refused).
    /// `.later` while the app is behind, its screen is covered, or the screen has not been quiet long enough;
    /// `.waitForTask` while the store holds no task; `.never` for the rest of the run.
    @discardableResult
    func considerAskingAtLaunch() async -> LaunchLocationQuestion.Decision {
        guard !questionSettled else { return .never }
        let shown = screen()
        let now = clock()
        if shown.inFront && shown.clear {
            if quietSince == nil { quietSince = now }
        } else {
            quietSince = nil
        }
        let situation = LaunchLocationQuestion.Situation(build: run.build, arguments: run.arguments,
                                                         isTestHost: run.isTestHost, companionsOn: companionsOn,
                                                         weatherOn: isOn, asked: hasAsked,
                                                         askedAt: defaults.object(forKey: Preferences.companionWeatherAskedAt) as? Date,
                                                         now: now, holdsTasks: storeHeldATask(), addedTaskHere: addedTaskHere,
                                                         isInFront: shown.inFront, isScreenClear: shown.clear,
                                                         quietFor: quietSince.map { now.timeIntervalSince($0) } ?? 0)
        let decision = LaunchLocationQuestion.decide(situation) { location.access() }
        switch decision {
        case .later, .waitForTask: return decision
        case .never:
            settleQuestion()
            return .never
        case .answered:
            settleQuestion()
            markAsked()
            await cameForward()
            return .answered
        case .ask:
            settleQuestion()
            // In a task of its own: the system's question takes the front from the app, which calls off the look for the
            // moment (`resignedActive`), and Apple Weather answers nobody who has been called off.
            await Task { await askAtLaunch() }.value
            return .ask
        }
    }

    /// Whether the store holds a task, read until the first time it does (then the question waits only for its
    /// moment): while the question looks every second, the store is counted at most until then.
    private func storeHeldATask() -> Bool {
        if heldATask { return true }
        heldATask = holdsTasks?() ?? false
        return heldATask
    }

    /// The question at its moment. Allowed: the weather starts. Refused: the switch goes off (as when refused from the
    /// switch) and Extras says why, with the way to the system's settings. Under `-askLocationAtLaunch dryrun` (Debug)
    /// the app's own alert stands in for it, and nothing else changes.
    private func askAtLaunch() async {
        let moment = addedTaskHere ? "after a task added here" : "on a store that holds tasks"
        if LaunchLocationQuestion.dryRun(run) {
            markAsked(on: clock())
            Self.log.info("Location question: the moment, \(moment, privacy: .public) (dry run: nothing asked)")
            dryRunAlert()
            return
        }
        Self.log.notice("Location question: asking, \(moment, privacy: .public)")
        await takeUp(await ask())
    }

    /// Settings' "Allow location…", for a device that holds no answer: the system's question, once more.
    func allowLocation() async {
        await takeUp(await ask())
    }

    /// The system's question. Marked asked before it shows, so a launch killed meanwhile never asks twice, and dated,
    /// so one left without an answer is not asked again by itself for a while (`LaunchLocationQuestion.askAgainAfter`).
    private func ask() async -> WeatherAccess {
        markAsked(on: clock())
        access = await location.requestAccess()
        Self.log.notice("Location question: \(String(describing: self.access), privacy: .public)")
        return access
    }

    /// `day`: when the system's question is about to show; nil when it was answered without one.
    private func markAsked(on day: Date? = nil) {
        asked = true
        defaults.set(true, forKey: Preferences.companionWeatherAsked)
        if let day { defaults.set(day, forKey: Preferences.companionWeatherAskedAt) }
    }

    /// What follows from the answer to a question HITList put by itself, or from the row in Settings.
    private func takeUp(_ answer: WeatherAccess) async {
        if answer.isRefused { switchOff() }
        guard answer == .allowed else {
            forget()
            tell()
            return
        }
        await cameForward()
    }

    private func switchOff() {
        isOn = false
        defaults.set(false, forKey: Preferences.companionWeather)
    }

    /// The permission changed with no question of ours waiting for it: answered after the wait was over, or in the
    /// system's settings with HITList still in front. Behind another app, coming back to the front reads it.
    private func accessChanged() {
        guard screen().inFront else { return }
        Task { await cameForward() }
    }

    /// The app came to the front (or has stayed there until the last look is an hour old): ask for the sky if that look
    /// is an hour old, and only if Weather and Companions are on and the permission allows it.
    func cameForward() async {
        defer { tell() }
        let now = clock()
        expireIfStale(now: now)
        // Never asked: nothing to read and nothing to ask for (the question is the launch's, or the switch's).
        guard isOn, companionsOn, hasAsked else {
            forget()
            return
        }
        access = location.access()
        guard access == .allowed else {
            forget()
            return
        }
        if let lookedAt, now.timeIntervalSince(lookedAt) < Self.refreshAfter { return }
        await observe()
    }

    /// Companions was switched on or off in Extras.
    func companionsChanged() async {
        if companionsOn { await cameForward() } else { forget() }
        tell()
    }

    // MARK: - The setting

    /// Switches Weather on or off. On asks for location the first time; refused, the setting stays off and `access`
    /// says why. Left without an answer it stays on, and Settings says so with a way to answer (round 44: it went off
    /// and was saved so, a minute after a question nobody had seen). Returns whether it is on.
    @discardableResult
    func setOn(_ on: Bool) async -> Bool {
        defer { tell() }
        throwsOfTheSwitch += 1
        let mine = throwsOfTheSwitch
        guard on else {
            switchOff()
            forget()
            return false
        }
        markAsked()
        access = location.access()
        if access == .notDetermined { access = await ask() }
        guard mine == throwsOfTheSwitch else { return isOn }
        guard !access.isRefused else {
            switchOff()
            forget()
            return false
        }
        isOn = true
        defaults.set(true, forKey: Preferences.companionWeather)
        guard access == .allowed else {
            forget()
            return true
        }
        if companionsOn { await observe() }
        return true
    }

    /// Reads the permission again for Settings, without asking or locating. Before the person has ever switched
    /// Weather on, nothing is read: Core Location is not touched.
    func refreshAccess() {
        guard hasAsked else { return }
        access = location.access()
        if access != .allowed, isOn { forget() }
        tell()
    }

    /// Apple's attribution for Settings, while Weather is on; the fallback (the name and the legal page) meanwhile or
    /// if Apple's answer never comes.
    func loadCredit() async {
        guard isShowing, credit == nil else { return }
        do {
            credit = try await weather.credit()
        } catch {
            Self.log.error("Weather attribution failed: \(Self.describe(error), privacy: .public)")
        }
    }

    // MARK: - Observing

    /// One fix, one weather request and one geocode for the zone. A failure keeps an observation still under three
    /// hours old and is not retried until the app next comes forward; a zone that cannot be found is nil.
    private func observe() async {
        guard !inFlight else { return }
        inFlight = true
        defer { inFlight = false }
        let began = clock()
        let place: CLLocation
        do {
            fixes += 1
            place = try await location.approximateLocation()
        } catch {
            Self.log.error("Weather unavailable: \(Self.describe(error), privacy: .public)")
            lastLookFailed = true
            expireIfStale(now: clock())
            return
        }
        var reading: WeatherReading?
        do {
            requests += 1
            reading = try await weather.currentCondition(at: place)
        } catch {
            Self.log.error("Weather unavailable: \(Self.describe(error), privacy: .public)")
        }
        let found = await findZone(at: place)
        // Switched off (or permission lost) while the answers were on their way: they are not the sky.
        guard isOn, access == .allowed, companionsOn else { return }
        let now = clock()
        if let answer = reading, now.timeIntervalSince(answer.date) >= Self.staleAfter {
            // Apple's conditions can be hours old themselves. That is no sky, and Settings and the log say so as for no answer.
            Self.log.error("Weather unavailable: the answer is over three hours old")
            reading = nil
        }
        lastLookFailed = reading == nil
        zone = found
        zoneAt = found == nil ? nil : now
        skySource.setTimeZone(found)
        if let reading {
            let observed = reading.sky
            sky = observed
            observedAt = reading.date
            lookedAt = began
            skySource.set(observed, at: reading.date)
            Self.log.info("Weather observed: \(observed.rawValue, privacy: .public) (\(reading.condition, privacy: .public))")
        }
        expireIfStale(now: now)
    }

    /// The fix's time zone, by Apple's geocoder; nil (one log line) when it cannot be found. The zone's name says
    /// roughly where the device is, so only a Debug build writes it to the log.
    private func findZone(at place: CLLocation) async -> TimeZone? {
        geocodes += 1
        do {
            let found = try await zones.timeZone(at: place)
            #if DEBUG
            Self.log.info("Weather zone: \(found?.identifier ?? "none", privacy: .public)")
            #else
            Self.log.info("Weather zone: \(found == nil ? "none" : found == TimeZone.current ? "the device's" : "another", privacy: .public)")
            #endif
            return found
        } catch {
            Self.log.error("Weather zone unavailable: \(Self.describe(error), privacy: .public)")
            return nil
        }
    }

    /// An observation older than three hours is `unknown`; a zone older than three hours is nil.
    private func expireIfStale(now: Date) {
        if let observedAt, now.timeIntervalSince(observedAt) >= Self.staleAfter {
            forget()
            return
        }
        if let zoneAt, now.timeIntervalSince(zoneAt) >= Self.staleAfter {
            zone = nil
            self.zoneAt = nil
            skySource.setTimeZone(nil)
        }
    }

    /// The sky is `unknown` and the zone nil: off, not allowed, stale.
    private func forget() {
        sky = .unknown
        observedAt = nil
        lookedAt = nil
        zone = nil
        zoneAt = nil
        if skySource.sky != .unknown || skySource.timeZone != nil { skySource.clear() }
    }

    /// An error in one line, without anything that could say where the device is.
    nonisolated static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(String(reflecting: type(of: error))) \(ns.domain) \(ns.code)"
    }
}

extension CompanionWeather {
    /// Whether the store holds any task, open or done (brief 209): one row counted at most, whatever the store's size.
    @MainActor
    static func holdsTasks(in context: ModelContext) -> Bool {
        var any = FetchDescriptor<TaskItem>()
        any.fetchLimit = 1
        return ((try? context.fetchCount(any)) ?? 0) > 0
    }

    /// A save by HITList's own sync engine (tasks from iCloud), told by the saving context's author.
    nonisolated static func isEnginesSave(_ note: Notification) -> Bool {
        (note.object as? ModelContext)?.author == SwiftDataSyncStore.author
    }

    /// Core Location, WeatherKit and Apple's geocoder on a device; the demo under `-seedDemoSky` (Debug builds).
    static func makeShared(arguments: [String] = CommandLine.arguments, sky: CompanionSkySource = .shared,
                           defaults: UserDefaults = AppGroup.defaults) -> CompanionWeather {
        #if DEBUG
        if let demo = DemoWeatherSource.requested(arguments: arguments) {
            return CompanionWeather(location: { demo }, weather: { demo }, zone: { demo }, sky: sky, defaults: defaults,
                                    onForTheRun: !demo.permission.isRefused, offForTheRun: demo.permission.isRefused,
                                    askedForTheRun: true)
        }
        #endif
        return CompanionWeather(location: { CoreLocationSource.forThisRun() }, weather: { WeatherKitSource() },
                                zone: { GeocoderZoneSource() }, sky: sky, defaults: defaults)
    }
}

extension Preferences {
    /// Settings → Extras → Weather (briefs 80, 83): the companion keeps local time and dresses for the weather. On
    /// by default since 0.9.3: a key never written reads on, so someone who switched it off in 0.9.2 keeps it off and
    /// everyone else is asked once at their next launch. Device-local, like every preference (the permission is the
    /// device's).
    static let companionWeather = "pref.companionWeather.enabled"
    static let companionWeatherDefault = true
    /// Set when the system's question may have been shown (the switch, or the first launch's question), before it
    /// is; until then Core Location is never touched, not even to read the permission.
    static let companionWeatherAsked = "pref.companionWeather.asked"
    /// The day it was last shown (round 44): one that left the device without an answer comes again by itself only
    /// `LaunchLocationQuestion.askAgainAfter` later. Never written before 1.0.3.
    static let companionWeatherAskedAt = "pref.companionWeather.askedAt"
}
