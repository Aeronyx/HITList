import Foundation
import CoreData
import CloudKit
import Network
import OSLog
import SwiftData
import SwiftUI
import HITListCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The single source of truth for sync status. Combines the iCloud account status, network
/// reachability and the CloudKit mirroring events that SwiftData's sync layer posts into `state`, and
/// writes every one of those signals to the sync log (`SyncLog.shared`; Settings → iCloud → Sync log).
@MainActor
@Observable
final class CloudSyncMonitor {
    static let shared = CloudSyncMonitor()
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "sync")

    enum Phase: String { case setup, importing, exporting }

    /// The persistent record of everything below (brief 25).
    let syncLog = SyncLog.shared

    /// The iCloud account status Settings, the profile menu and the reset guard read: CloudKit's answer steadied
    /// (`AccountSteadiness`), so a blip in which the account comes back the same shows nothing and runs nothing (no
    /// banner, no cleared reminders). Nil until the first check returns.
    private(set) var accountStatus: CKAccountStatus?
    /// CloudKit's own latest answer: the sync state, the watchdog and the log use it.
    private(set) var rawAccountStatus: CKAccountStatus?
    @ObservationIgnored private var accountSteadiness = AccountSteadiness()
    @ObservationIgnored private var accountSteadyTimer: Task<Void, Never>?
    /// Nil until NWPathMonitor reports the first path.
    private(set) var isOnline: Bool?
    /// The network runs through a VPN, or another tunnel (`SyncPlace.isTunnel`).
    private(set) var hasTunnel = false
    private(set) var lastImportAt: Date?
    private(set) var lastExportAt: Date?
    /// When the latest export that finished well had started, in this session (brief 81). An export sends every change
    /// not yet sent when it starts, so a save made before this moment has reached iCloud: a widget's completion leaves
    /// the widget only then (`WidgetCompletionCenter`). `.cloudKitExportSucceeded` follows each such export.
    @ObservationIgnored private(set) var lastExportStartedAt: Date?
    /// When the latest import or export finished in this session (not restored at launch, unlike the two
    /// above). Its advances drive the sync dot's pulse and Settings' "Synced just now" checkmark
    /// (`SyncConfirmation`).
    private(set) var lastChangeAt: Date?
    /// Which phase set `lastChangeAt`, for the log.
    private(set) var lastChangePhase: Phase?
    /// "Sync paused: <reason>" text for the latest failure.
    private(set) var lastErrorReason: String?
    /// Domain, code, description and CloudKit userInfo of the latest failure, for the Details disclosure.
    private(set) var lastErrorDetail: String?
    private(set) var lastErrorAt: Date?
    /// Shown as a banner above the lists after a sign-out or an account switch.
    private(set) var accountNotice: AccountWatch.Notice?
    private var signedOutDismissed = false
    private let accountWatch = AccountWatch(defaults: AppGroup.defaults)
    /// Events that have started and not ended, by identifier, with their start time.
    private var inFlight: [UUID: Date] = [:]
    /// Which of `inFlight` are imports (`isImporting`).
    @ObservationIgnored private var inFlightImports: Set<UUID> = []
    /// The signed-in iCloud account as `AccountIdentity.key`, once CloudKit confirmed it in this process;
    /// nil before that, signed out, or without CloudKit. Never the account's record name.
    private(set) var accountKey: String?

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var loggedState: String?
    private let pathMonitor = NWPathMonitor()
    /// The last network description written to the sync log ("reachable via wifi").
    @ObservationIgnored private var loggedNetwork: String?
    /// The account status last written to the sync log in this session.
    @ObservationIgnored private var loggedAccount: CKAccountStatus?
    @ObservationIgnored private var lastAccountCheck: Date?
    @ObservationIgnored private var started = false

    /// The 5-second rule (`SyncWatchdog`): fed the same signals as the log; what it finds is logged.
    @ObservationIgnored private var watchdog = SyncWatchdog()
    /// Its one timer, armed for the next deadline only.
    @ObservationIgnored private var watchdogTimer: Task<Void, Never>?
    /// The start of the oldest event still running after `SyncWatchdog.Rules.stalledAfter` while
    /// nothing stood in its way, or of the first save that waited that long for an export with nothing running;
    /// nil when nothing is stalled.
    private(set) var stalledSince: Date?
    /// Which of the two (`SyncWatchdog.Stall`), for Settings' "Sync is stuck" row.
    private(set) var stall: SyncWatchdog.Stall?
    /// When the app last stopped being active, to tell a real return from a click into the window.
    @ObservationIgnored private var inactiveSince: Date?

    static let lastImportKey = "sync.lastImportAt"
    static let lastExportKey = "sync.lastExportAt"
    /// Written by 0.9.4 to 0.9.9 (brief 95's beats); removed at launch.
    static let lastConfirmedKey = "sync.lastConfirmedAt"

    // MARK: - When the bolt may be filled (0.9.10)

    /// Hollow from a launch until the mirror's first import of the session, filled after it (`SyncSessionGate`). Fed by
    /// the mirror's own events only: nothing here asks iCloud anything.
    @ObservationIgnored private var sessionGate = SyncSessionGate()
    /// The session still waits for its first import, or for its first comparison with iCloud's records: the words say
    /// "checking…" (`SyncWords`).
    private(set) var isChecking = false
    /// When the bolt last had reason to be filled: the read that found this device and iCloud the same, and each
    /// import or export that finished well after it. Each advance may play the bolt's "good to go" (`BoltStrikeGate`
    /// decides whether it does).
    private(set) var confirmedAt: Date?
    /// When the bolt last filled on the engine with no sync behind it (`SyncEngineSteadiness.filledWithoutASync`):
    /// the bolt's strike gate hears it and spends the strike it had armed.
    private(set) var filledQuietlyAt: Date?
    @ObservationIgnored private var container: ModelContainer?
    /// The app is in front (iPhone, iPad): the process runs and the marks can be seen.
    @ObservationIgnored private var isInFront = false
    @ObservationIgnored private var gateTimer: Task<Void, Never>?
    /// What "Marks show: …" said last, so the log gets a line per change of look or words.
    @ObservationIgnored private var loggedMarks: String?

    // MARK: - Whether the records are the same (0.9.11)

    /// Filled only once a fresh read of iCloud's records found them the same as this device's (`SyncRecordCheck`).
    /// A read is started by something that happened (the session's first import, a return after a while, trouble
    /// clearing, a repair in Check iCloud…), never by a timer of its own. Nothing is repaired by itself: a record
    /// here and not in iCloud was never sent, or was deleted elsewhere, and only the person knows which.
    @ObservationIgnored private var recordCheck = SyncRecordCheck()
    /// What reads iCloud for it; tests answer instead.
    @ObservationIgnored var recordReader: ICloudZoneReading = ICloudZoneReader()
    @ObservationIgnored private var recordTimer: Task<Void, Never>?
    @ObservationIgnored private var recordRead: Task<Void, Never>?
    /// The mirror reported trouble when the state was last looked at: its clearing asks for a read.
    @ObservationIgnored private var rawShowedTrouble = false
    /// The mirror has ended an import in this launch, well or badly (`SyncEngineAutoMove` R1: patience with a mirror
    /// that does not catch up never runs out before the mirror had this launch's chance).
    private(set) var importEndedThisLaunch = false
    /// What the last believed comparison found to differ; nil while the two agree or nothing is known. Settings shows
    /// a note under the status line from it.
    private(set) var recordDifference: SyncRecordCheck.Difference?
    /// That difference has lasted (`SyncRecordCheck.Rules.patience`): the person may have to settle it.
    private(set) var recordDifferenceIsStuck = false

    /// Since when this store has differed from iCloud, kept across launches.
    static let differingSinceKey = "sync.differingSince"

    /// The defaults key for this store's `key` (`lastImportKey`, `lastExportKey`). Every build on a device
    /// shares the app group's defaults, so a Debug build's own store (HITList-Development.store) quoted the
    /// TestFlight app's sync times ("Synced just now" for a store that never synced). The real store keeps
    /// the plain key, so 0.3.5's times carry over.
    nonisolated static func syncTimeKey(_ key: String, storeName: String = ModelContainerFactory.storeName) -> String {
        storeName == ModelContainerFactory.mainStoreName ? key : "\(key).\(storeName)"
    }

    /// Re-checking the account on activation is a CloudKit call; the Mac activates on every click into
    /// the window, so at most once a minute.
    static let accountRecheckInterval: TimeInterval = 60

    private init() {
        // Remembered across launches so the status reads "Synced 3 hr ago" before the first event arrives.
        // `shared` is first touched after `SyncStoreGuard` has picked the store, so these are its own.
        lastImportAt = AppGroup.defaults.object(forKey: Self.syncTimeKey(Self.lastImportKey)) as? Date
        lastExportAt = AppGroup.defaults.object(forKey: Self.syncTimeKey(Self.lastExportKey)) as? Date
        watchdog = SyncWatchdog(lastExportAt: lastExportAt, lastImportAt: lastImportAt)
        accountSteadiness = AccountSteadiness(remembered: accountWatch.lastStatus)
        troubleTracker = SyncTroubleTracker(defaults: AppGroup.defaults)
        recordCheck = SyncRecordCheck(differingSince: AppGroup.defaults.object(forKey: Self.syncTimeKey(Self.differingSinceKey)) as? Date)
    }

    /// The latest moment anything is known to have reached or come from iCloud: the mirror's last import or export; on
    /// HITList's own engine, its last fetch or accepted send.
    var lastSyncedAt: Date? {
        if isOnEngine { return SyncEngineMarks.lastSynced(SyncEngineBoard.shared.status) }
        return [lastImportAt, lastExportAt].compactMap { $0 }.max()
    }

    /// What every sync mark shows (the bolt, the dot, Settings' status lines, the Account row): `rawState` steadied
    /// over time (`SyncSteadiness`, brief 78), so it says "status is green" and keeps still rather than reporting
    /// every export and import, and shows trouble only once it stayed; then never "synced" before the session's first
    /// import (`SyncSessionGate`).
    /// On HITList's own engine, the engine's exact status instead (`SyncEngineMarks.state` of the board's status, read
    /// as it is now, so a view sees a change at once), and nothing of the above runs.
    var state: SyncState {
        if isOnEngine {
            _ = engineTick  // a deadline or a new session (`engineChanged`) redraws what reads this
            let now = Date()
            return engineShown(engineMarks(now: now), engineActivity(now: now), at: now)
        }
        return displayState ?? shownState ?? rawState
    }

    /// The engine's own marks on the engine, the marks as they are drawn on the mirror: what a report quotes (a
    /// support report that said "Synced" while a change waited would mislead whoever reads it).
    var stateForReports: SyncState { isOnEngine ? engineMarks(now: Date()) : state }

    /// What the marks show of the engine's own `raw` marks (`SyncEngineSteadiness`). The Debug demo's made-up status
    /// stands as it is: it is there to draw each look.
    private func engineShown(_ raw: SyncState, _ activity: SyncEngineSteadiness.Activity, at now: Date) -> SyncState {
        #if DEBUG
        if SyncEngineDemo.requested != nil { return raw }
        #endif
        return engineSteady.shown(raw, activity, at: now)
    }

    /// `state`'s words, for the bolt's label and Settings (`SyncWords`): "Synced 3 min ago", "Last synced 3 min ago,
    /// checking…".
    /// `isCounting` false: without a number that counts down, for what is not drawn again every second (the bolt).
    func statusWords(now: Date = Date(), isCounting: Bool = true) -> String {
        // The move made by the app itself (brief 167, off in 0.9.15: `shared` is nil): its one line while a device
        // waits to join the new sync or to be reopened.
        if !isOnEngine, let line = SyncEngineAutoMove.Runner.shared?.line { return line }
        if isOnEngine, !isCounting { return state.calmSummary(now: now) }
        return SyncWords.status(state: state, waiting: isChecking, lastSynced: lastSyncedAt, now: now)
    }

    /// Under the status line while iCloud has answered nothing for a while over a VPN (`SyncWords.tunnelNote`).
    var tunnelNote: String? {
        guard isOnEngine else { return nil }
        let board = SyncEngineBoard.shared
        #if DEBUG
        if SyncEngineDemo.showsTunnel { return SyncWords.tunnelNote }
        #endif
        return SyncWords.tunnelNote(trouble: board.status?.trouble, unanswered: board.unanswered, hasTunnel: hasTunnel,
                                    isOnline: isOnline ?? true)
    }

    /// Whether iCloud can't be reached or is busy, as the marks say it: Try Now stands beside the words then.
    var canTryNow: Bool {
        guard isOnEngine, case .engine(let marks) = state, marks.retry != nil else { return false }
        return SyncEngineBoard.shared.status?.trouble?.isBinding != true
    }

    /// What the marks draw: the steadied state held to the session gate, once there is one.
    private var displayState: SyncState?

    /// What the signals say this instant (`SyncState.derive`): the sync log's "Sync state:" lines and the strike
    /// gate read it, unchanged.
    var rawState: SyncState {
        // HITList's own engine says exactly what is so; `state` is what a session's ordinary work shows of it.
        if isOnEngine { return engineMarks(now: Date()) }
        #if DEBUG
        if let replayed = SyncReplayPlayer.shared.state { return replayed }
        #endif
        return SyncState.derive(
            cloudKitEnabled: ModelContainerFactory.isCloudKitEnabled,
            localOnlyReason: ModelContainerFactory.localOnlyReason,
            account: rawAccountStatus,
            isOnline: isOnline ?? true,
            isSyncing: isSyncing,
            lastSynced: lastSyncedAt,
            lastError: both(lastErrorReason, lastErrorAt),
            stalledSince: stalledSince
        )
    }

    /// `state` once the first raw state was seen.
    private var shownState: SyncState?
    @ObservationIgnored private var steadiness = SyncSteadiness()
    /// Stretches of trouble, for the sync log's "Sync recovered after …" line (kept across launches).
    @ObservationIgnored private var troubleTracker = SyncTroubleTracker()
    /// Wakes the steadiness at its next deadline: one sleep at a time.
    @ObservationIgnored private var steadyTimer: Task<Void, Never>?

    /// An event that never reports its end (the process lost track of it) stops counting after 10 minutes.
    /// Before that, one running for two minutes makes the state say sync is stuck (`stalledSince`) instead
    /// of "Syncing…", and then, once it stopped counting, a "Synced" that wasn't true.
    private var isSyncing: Bool {
        let cutoff = Date().addingTimeInterval(-600)
        return inFlight.values.contains { $0 > cutoff }
    }

    /// An import is running (and started less than ten minutes ago, like `isSyncing`). `Deduplicator` waits
    /// for it: the import's own end triggers the next pass.
    var isImporting: Bool {
        let cutoff = Date().addingTimeInterval(-600)
        return inFlightImports.contains { inFlight[$0].map { $0 > cutoff } ?? false }
    }

    // MARK: - Starting

    /// Called once from `HITListApp.init`, before the container opens, so the setup event is seen.
    func start() {
        guard !started else { return }
        started = true
        LaunchTiming.mark("monitor")
        recordLaunch()
        refreshAccountStatus()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            MainActor.assumeIsolated {
                self?.record(event)
                self?.stateChanged()
            }
        })
        observers.append(center.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.accountChangeNotified() }
        })
        // Local saves: the time is taken on the saving thread, before the export it triggers can start.
        // Only the task store's entities count. TipKit keeps its tips, events and rules in a SwiftData store of
        // its own in this process and posts the same notification for them (CoreTipRecord, CoreEventRecord,
        // CoreRuleRecord); they never reach CloudKit, and counting them had the watchdog report an export
        // overdue that was never due (a friend's first Mac session, 2026-11-06).
        let synced = Self.syncedEntityNames
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] note in
            let at = Date()
            let summary = SaveSummary(userInfo: note.userInfo, only: synced)
            guard summary.total > 0 else { return }
            Task { @MainActor in self?.localSaved(summary, at: at) }
        })
        observeLifecycle(center)
        #if os(iOS)
        // iOS may launch the app in the background (a push, a widget's button): the minute of silence counts from the
        // first time the app is in front, when someone can see the bolt (`sceneChanged`).
        sessionGate.suspend(true, at: Date())
        // And nothing is read from iCloud for the record check until then.
        recordCheck.suspend(true)
        #endif
        forgetBeats()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let description = Self.describe(path)
            let tunnel = SyncPlace.isTunnel(path)
            // The engine's road reads it on a thread of its own, there and then.
            SyncPlace.shared.path(isReachable: online, SyncPlace.kind(of: path), hasTunnel: tunnel)
            Task { @MainActor in self?.networkChanged(online: online, description: description, hasTunnel: tunnel) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.trammells.hitlist.network"))
        AccountSwitch.simulateIfRequested()
        // HITList's own engine (round 28): its lines go to the sync log through the one door, and a change of which
        // engine runs, or of its status, reaches the marks (`boardChanged`).
        SyncEngineBoard.shared.onLog = { [weak self] line, level, fields in
            self?.write(.note, "Engine: \(line)", level: level, fields: fields)
        }
        observeBoard()
        // The engine was chosen before the monitor started: no change will say so. (Never on the mirror, where
        // nothing here may run earlier than it did.)
        if isOnEngine { boardChanged() }
    }

    /// What `HITListApp.init` did before opening the store: waited for a relaunched-from instance to
    /// exit (`SyncRecovery`), or moved a Development build to its own store (`SyncStoreGuard`).
    func recordLaunchGuards(waitedForPrevious: TimeInterval?, isolatedStoreSuffix: String?) {
        if let waitedForPrevious {
            write(.note, "Relaunched to restart sync; waited \(SyncLogFormat.duration(waitedForPrevious)) for the previous instance to quit",
                  level: .notice)
        }
        if let isolatedStoreSuffix {
            write(.note, "Development build: using HITList-\(isolatedStoreSuffix).store, apart from the TestFlight build's Production store",
                  fields: ["store": ModelContainerFactory.groupStoreURL?.lastPathComponent ?? "default location"])
        }
    }

    /// Called from `HITListApp.init` once `ModelContainerFactory.make()` returned.
    func containerReady(_ container: ModelContainer) {
        LaunchTiming.mark("store")
        self.container = container
        // On HITList's own engine the store has no CloudKit of its own, and the engine is made a moment later: without this
        // the marks said "Local only: syncs on HITList's own engine, not SwiftData's mirror" at every launch (round 45).
        if ModelContainerFactory.isOwnEngineEnabled { SyncEngineBoard.shared.opened(for: .own) }
        let url = container.configurations.first?.url
        var fields = ["store": url.map(SyncLogText.shownPath) ?? "unknown"]
        if ModelContainerFactory.didResetStore { fields["reset"] = "store moved to Trash; CloudKit re-imports" }
        if isOnEngine {
            write(.container, "Store opened for HITList's own engine (the mirror is off)", level: .notice, fields: fields)
        } else if ModelContainerFactory.isCloudKitEnabled {
            write(.container, "Store opened with CloudKit sync", level: .notice, fields: fields)
        } else {
            if let error = ModelContainerFactory.startupError { fields["startupError"] = error }
            write(.container, "Store opened without CloudKit: \(ModelContainerFactory.localOnlyReason)",
                           level: ModelContainerFactory.startupError == nil ? .notice : .error, fields: fields)
        }
        // The mirror imports at every launch: until that import is in, nothing has been fetched for this session,
        // and until a comparison follows it, nothing says the two hold the same records.
        #if DEBUG
        // `-syncCheckHide N`, on a side store only: iCloud read as if it lacked N filters and labels.
        if let hidden = HidingZoneReader.requested(), !ModelContainerFactory.isMainStoreOpen {
            recordReader = HidingZoneReader(count: hidden)
        }
        #endif
        if ModelContainerFactory.isCloudKitEnabled, !isOnEngine {
            sessionGate.begin(at: Date())
            if Self.checksRecords { recordCheck.begin(at: Date()) }
        }
        #if DEBUG
        // `-syncEngineDemo <state>`, on a side store only: the engine's marks with a made-up status (`SyncEngineDemo`).
        SyncEngineDemo.applyIfRequested(container: container)
        #endif
        // The first state the marks show: only now is it known whether this launch syncs at all.
        stateChanged()
        logStoreCounts("at launch")
    }

    private func recordLaunch() {
        let env = SyncEnvironment.current
        let store = ModelContainerFactory.groupStoreURL
        var fields: [String: String] = [
            "version": AppInfo.version,
            "build": AppInfo.build,
            "platform": Self.platform,
            "os": AppInfo.osVersion,
            "device": AppInfo.deviceModel,
            "cloudKit": env.cloudKit.rawValue,
            "push": env.push ?? "unknown",
            "channel": env.channel.rawValue,
            "pid": "\(ProcessInfo.processInfo.processIdentifier)",
            "store": store.map(SyncLogText.shownPath) ?? "default location (app group unavailable)",
            "storeSize": Self.storeSize(at: store).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "none yet",
            "lastImport": lastImportAt.map { SyncState.relative($0, now: Date()) } ?? "never",
            "lastExport": lastExportAt.map { SyncState.relative($0, now: Date()) } ?? "never",
        ]
        if AppGroup.defaults.bool(forKey: "disableCloudKit") { fields["iCloudSync"] = "turned off in settings" }
        write(.launch, "Launch HITList \(AppInfo.versionLabel) · \(Self.platform) · \(env.cloudKit.rawValue) · \(env.channel.rawValue)",
                       level: .notice, fields: fields)
    }

    #if os(macOS)
    static let platform = "macOS"
    #else
    static let platform = "iOS"
    #endif

    /// The SQLite file and its -wal and -shm companions, in bytes; nil when there is no store yet.
    static func storeSize(at url: URL?) -> Int64? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return [url.path, url.path + "-wal", url.path + "-shm"].reduce(Int64(0)) { total, path in
            total + (((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    // MARK: - Lifecycle

    private func observeLifecycle(_ center: NotificationCenter) {
        #if os(macOS)
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.write(.scene, "Mac going to sleep", fields: self?.inFlightFields() ?? [:])
                self?.engineSteady.left(at: Date())
                self?.watch(.suspended(at: Date()))
                self?.sessionGate.suspend(true, at: Date())
                self?.recordCheck.suspend(true)
            }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.write(.scene, "Mac woke from sleep")
                self?.watch(.resumed(at: Date()))
                self?.sessionGate.suspend(false, at: Date())
                self?.recordCheck.suspend(false)
                self?.recordCheck.returned(at: Date())
                // On the engine: a Mac that slept in front of its person is back as from any time away (a session
                // and its sync after a minute); one asleep behind other apps only stops counting the sleep.
                if NSApplication.shared.isActive { self?.macCameForward() } else { self?.engineSteady.resumed(at: Date()) }
                // A request from before the sleep is worth nothing, and what changed elsewhere meanwhile told no push.
                if self?.isOnEngine == true { SyncEngine.shared?.networkLives(.front) }
                self?.publishShown(Date())
                self?.refreshAccountStatus(force: true)
            }
        })
        // A Mac app left for another and come back to keeps its scene's phase (it stays "active"), so nothing above
        // hears of it. On the engine, back after a minute away is a new session, as on the iPhone: hollow until a
        // sync asked for now has ended (round 35).
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.engineSteady.left(at: Date())
                self?.seenChanged()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.seenChanged()
                self?.macCameForward()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.seenChanged() }
        })
        let terminate = NSApplication.willTerminateNotification
        #else
        // The device was unlocked: its Wi-Fi may have slept meanwhile, and a request with it.
        observers.append(center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SyncEngine.shared?.networkLives(.unlocked) }
        })
        let terminate = UIApplication.willTerminateNotification
        #endif
        observers.append(center.addObserver(forName: terminate, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recordQuit() }
        })
    }

    #if os(macOS)
    /// The window can be seen, or no longer: the engine's waits are the short ones where its words are read.
    private func seenChanged() {
        let isSeen = SyncPlace.isSeen
        guard isSeen != SyncPlace.shared.now.isInFront else { return }
        SyncPlace.shared.inFront(isSeen)
        if isOnEngine { SyncEngine.shared?.seenChanged() }
    }

    /// HITList is the active app again. After `SyncEngineSteadiness.Windows.away` that is a new session on the
    /// engine, and its own sync is asked for here (the iPhone's comes from the scene's phase, `HITListApp`).
    private func macCameForward() {
        let now = Date()
        let session = engineSteady.sessionFrom, leftAt = engineSteady.leftAt
        engineSteady.cameForward(at: now)
        if engineSteady.sessionFrom != session { engineErrorSince = SyncEngineMarks.errorSince(engineErrorSince, leftAt: leftAt, backAt: now) }
        guard isOnEngine else { return }
        if engineSteady.sessionFrom != session { SyncEngine.shared?.cameForward() }
        engineChanged()
    }
    #endif

    /// From `HITListApp`'s `scenePhase`: logged, and on activation the account is checked again and the
    /// watchdog measures whether an import follows. On iOS the background suspends the process, so the
    /// watchdog's clocks pause; a Mac app keeps running in the background and keeps its clocks.
    func sceneChanged(to phase: ScenePhase) {
        let now = Date()
        switch phase {
        case .active:
            let idle = inactiveSince.map { now.timeIntervalSince($0) }
            inactiveSince = nil
            write(.scene, "App active", fields: idle.map { ["away": SyncLogFormat.duration($0)] } ?? [:])
            #if os(iOS)
            watch(.resumed(at: now))
            // What the marks counted while the app was suspended says nothing about now: coming back never flashes
            // trouble for having been away, and the wait for a first import counts from now.
            if !isInFront { steadiness.resumed(at: now) }
            isInFront = true
            sessionGate.suspend(false, at: now)
            recordCheck.suspend(false)
            #endif
            // Back in the app: the mirror imports now by itself; a comparison follows it if the last one is old.
            recordCheck.returned(at: now)
            // On the engine, back after a minute away is a new session: hollow until its own sync has ended. A Mac's
            // scene is "active" whenever its window shows, in front or not: there the app's own activation says it
            // (`macCameForward`), and a launch behind other apps is not yet in front.
            let session = engineSteady.sessionFrom, leftAt = engineSteady.leftAt
            #if os(macOS)
            seenChanged()
            if NSApplication.shared.isActive { engineSteady.cameForward(at: now) }
            #else
            SyncPlace.shared.inFront(true)
            engineSteady.cameForward(at: now)
            #endif
            // Trouble from before the app was put away has not lasted: nothing could be tried meanwhile. (George's iPhone,
            // 2026-12-30: red the moment it was taken out, on the word of a request from two minutes before.)
            if engineSteady.sessionFrom != session { engineErrorSince = SyncEngineMarks.errorSince(engineErrorSince, leftAt: leftAt, backAt: now) }
            if isOnEngine { engineChanged() }
            publishShown(now)
            watch(.activated(at: now, idle: idle))
            refreshAccountStatus()
        case .inactive:
            if inactiveSince == nil { inactiveSince = now }
            engineSteady.left(at: now)
            write(.scene, "App inactive")
        case .background:
            if inactiveSince == nil { inactiveSince = now }
            engineSteady.left(at: now)
            write(.scene, "App in background", fields: inFlightFields())
            #if os(iOS)
            SyncPlace.shared.inFront(false)
            watch(.suspended(at: now))
            isInFront = false
            sessionGate.suspend(true, at: now)
            recordCheck.suspend(true)
            publishShown(now)
            #endif
        @unknown default:
            write(.scene, "App phase \(String(describing: phase))")
        }
    }

    private func recordQuit() {
        let fields = inFlightFields()
        write(.scene, "Quitting", level: fields.isEmpty ? .info : .notice, fields: fields)
    }

    /// What is still running or waiting: "1 running for 7 min 37 s", saves not exported yet.
    private func inFlightFields() -> [String: String] {
        var fields: [String: String] = [:]
        if !inFlight.isEmpty {
            let now = Date()
            let running = inFlight.values.sorted().map { SyncLogFormat.duration(now.timeIntervalSince($0)) }
            fields["inFlight"] = "\(inFlight.count) running for \(running.joined(separator: ", "))"
        }
        if watchdog.waitingSaves > 0 { fields["savesNotExported"] = "\(watchdog.waitingSaves)" }
        if watchdog.waitingPushes > 0 { fields["pushesNotImported"] = "\(watchdog.waitingPushes)" }
        return fields
    }

    // MARK: - Watchdog

    /// Feeds the watchdog one signal (or only the time), logs what it found unless `log` is false, and
    /// re-arms its single timer. Returns the findings, so an event's own line can carry its latency.
    @discardableResult
    func watch(_ signal: SyncSignal?, log: Bool = true) -> [SyncWatchdog.Finding] {
        // The watchdog watches the mirror: on HITList's own engine it neither runs nor arms a timer.
        if isOnEngine {
            watchdogTimer?.cancel()
            watchdogTimer = nil
            return []
        }
        let now = Date()
        var findings = signal.map { watchdog.handle($0) } ?? []
        findings += watchdog.tick(now)
        if log { writeFindings(findings) }
        let found = watchdog.stall(now: now)
        if found != stall { stall = found }
        if found?.since != stalledSince {
            stalledSince = found?.since
            stateChanged()
        }
        armWatchdog(after: now)
        return findings
    }

    private func writeFindings(_ findings: [SyncWatchdog.Finding]) {
        for finding in findings where finding.isLogged {
            write(.watchdog, finding.message(rules: watchdog.rules), level: finding.level, fields: finding.fields)
        }
    }

    /// One `Task.sleep` until the next deadline: nothing runs while nothing is pending.
    private func armWatchdog(after now: Date) {
        watchdogTimer?.cancel()
        guard let next = watchdog.nextDeadline(after: now) else {
            watchdogTimer = nil
            return
        }
        let delay = max(0.01, next.timeIntervalSince(now)) + 0.02
        watchdogTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.watch(nil)
        }
    }

    // MARK: - Account

    /// Also serves a second purpose: it is a real, non-optimizable use of CloudKit at launch, which
    /// keeps the framework linked and loaded. On macOS 26 the App Sandbox denies the cloudd lookup
    /// (CKError 6) for sandboxed apps that reach CloudKit only lazily through SwiftData.
    func refreshAccountStatus(force: Bool = false) {
        let now = Date()
        if !force, let last = lastAccountCheck, now.timeIntervalSince(last) < Self.accountRecheckInterval { return }
        lastAccountCheck = now
        let container = CKContainer(identifier: HITListSchema.cloudKitContainerID)
        container.accountStatus { [weak self] status, error in
            Task { @MainActor in
                if let error {
                    self?.write(.account, "Account check failed: \(SyncState.shortReason(for: error))",
                                level: .error, fields: SyncLogFormat.errorFields(error))
                }
                self?.accountStatusChanged(to: status, container: container)
            }
        }
    }

    /// `CKAccountChanged` comes in bursts (a dozen within a second on a simulator without an account, as
    /// CloudKit's own account monitor re-reads the account): one log line per burst, and one account
    /// check half a second after it ends, always made, since a real sign-out must not wait a minute.
    private func accountChangeNotified() {
        accountChangeCount += 1
        // The burst's own check comes half a second after it ends; a retry waiting for its turn isn't needed.
        accountRetry?.cancel()
        accountRetry = nil
        if accountChangeCount == 1 { write(.account, "CKAccountChanged received", level: .notice) }
        accountChangeBurst.schedule { [weak self] in
            guard let self else { return }
            if self.accountChangeCount > 1 {
                self.write(.account, "CKAccountChanged burst ended", fields: ["notifications": "\(self.accountChangeCount)"])
            }
            self.accountChangeCount = 0
            self.refreshAccountStatus(force: true)
        }
    }

    @ObservationIgnored private let accountChangeBurst = Debouncer(delay: .milliseconds(500))
    @ObservationIgnored private var accountChangeCount = 0

    /// After iCloud answers "temporarily unavailable" or "could not determine", HITList asks again after each of these
    /// (seconds), then stops until something else asks (a CKAccountChanged burst, coming back to the app, a good sync):
    /// CloudKit doesn't promise another CKAccountChanged when the account comes back (brief 78), and until it is asked
    /// again the sync state keeps saying the account is unavailable. A few bounded retries, not polling.
    static let accountRetryDelays: [TimeInterval] = [15, 60, 300]

    /// The delay before retry number `attempt` (0-based), or nil once they are used up.
    nonisolated static func accountRetryDelay(attempt: Int) -> TimeInterval? {
        accountRetryDelays.indices.contains(attempt) ? accountRetryDelays[attempt] : nil
    }

    @ObservationIgnored private var accountRetry: Task<Void, Never>?
    @ObservationIgnored private var accountRetryAttempt = 0

    /// Schedules the next bounded retry while the answer is a blip; any definite answer ends the retries.
    private func scheduleAccountRetry(after status: CKAccountStatus) {
        guard AccountSteadiness.isBlip(status) else {
            accountRetry?.cancel()
            accountRetry = nil
            accountRetryAttempt = 0
            return
        }
        guard accountRetry == nil, let delay = Self.accountRetryDelay(attempt: accountRetryAttempt) else { return }
        accountRetryAttempt += 1
        let attempt = accountRetryAttempt
        accountRetry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.accountRetry = nil
            self.write(.account, "Asking iCloud for the account again (\(attempt) of \(Self.accountRetryDelays.count))",
                       fields: ["after": SyncLogFormat.duration(delay), "last": Self.describe(status)])
            self.refreshAccountStatus(force: true)
        }
    }

    /// After a reset the old store's sync times no longer describe this store; the watchdog forgets them
    /// too, so the re-import counts as a first import (`SyncWatchdog.Rules.firstImportStalledAfter`).
    /// An account switch does the same (`AccountSwitch`): the times were the other account's.
    func forgetLastSync(reason: String = "Local store was reset") {
        lastImportAt = nil
        lastExportAt = nil
        watchdog.forgetLastSync()
        AppGroup.defaults.removeObject(forKey: Self.syncTimeKey(Self.lastImportKey))
        AppGroup.defaults.removeObject(forKey: Self.syncTimeKey(Self.lastExportKey))
        write(.note, "\(reason); sync times cleared", level: .notice)
        // The marks forget them too: nothing has synced for this store or account yet.
        steadiness = SyncSteadiness()
        // And the session: an import was about the other store or account.
        confirmedAt = nil
        if ModelContainerFactory.isCloudKitEnabled, container != nil, !isOnEngine {
            sessionGate.begin(at: Date())
            if Self.checksRecords { recordCheck.begin(at: Date()) }
        }
        stateChanged()
    }

    /// `AccountSwitch.simulateIfRequested` (Debug only): the banner a real switch would show.
    func simulateSwitchNotice() {
        setNotice(.switched)
    }

    #if DEBUG
    /// `SyncReplayPlayer` (Debug only): a replayed sync finished, so the marks see the advance a real one makes.
    func replayChange(at date: Date, phase: Phase) {
        lastChangeAt = date
        lastChangePhase = phase
        // The strike follows `confirmedAt`: a replayed sync stands for a real one.
        confirmedAt = date
    }

    /// `SyncReplayPlayer` (Debug only): the account status the replay is at, for what reads it (the profile menu's
    /// iCloud line). Nothing else runs: no account check, no notice, no hygiene.
    func replayAccount(_ status: CKAccountStatus) {
        let now = Date()
        rawAccountStatus = status
        accountSteadiness.observe(status, at: now)
        applyShownAccount(now)
    }

    /// `SyncReplayPlayer` (Debug only): the replayed raw state moved on.
    func replayStateChanged() {
        stateChanged()
    }

    /// `SyncReplayPlayer` (Debug only): the replay begins as a launch would, so the marks start afresh from its first
    /// state rather than from the Debug run's own (local only, with sync off).
    func replayStarted() {
        steadiness = SyncSteadiness()
        stateChanged()
    }
    #endif

    /// The bolt played its "you're good to go" (`BoltStrikeGate`): the marks turn green with it (`SyncSteadiness`).
    func goodToGo() {
        let now = Date()
        steadiness.goodToGo(at: now)
        publishShown(now)
    }

    func dismissAccountNotice() {
        if accountNotice == .signedOut { signedOutDismissed = true }
        accountNotice = nil
    }

    private func accountStatusChanged(to status: CKAccountStatus, container: CKContainer) {
        let now = Date()
        // The previous launch's status counts too: signing out while the app was closed is still a sign-out.
        let previous = rawAccountStatus ?? accountWatch.lastStatus
        rawAccountStatus = status
        // The sync log (mirrored to os.Logger) records the status once per change.
        if loggedAccount != status {
            let changed = loggedAccount.map { $0 != status } ?? (previous != nil && previous != status)
            let text = changed ? "iCloud account: \(Self.describe(loggedAccount ?? previous)) → \(Self.describe(status))"
                               : "iCloud account: \(Self.describe(status))"
            write(.account, text, level: changed || status != .available ? .notice : .info)
            loggedAccount = status
            // Brief 95: what the store holds as the account changes, and again after the import that follows.
            if changed {
                logStoreCounts("as the account turned \(Self.describe(status))")
                countAfterNextImport = "after the first import since the account turned \(Self.describe(status))"
            }
        }
        // Signed out, restricted or "sign in again" means nothing can sync; "could not determine" doesn't say.
        let blocking: [CKAccountStatus] = [.noAccount, .restricted, .temporarilyUnavailable]
        watch(.account(available: !blocking.contains(status), description: Self.describe(status), at: now))
        // What the screen shows and what acts on a change follow the steadied status (brief 78): a blip in which the
        // account comes back the same shows nothing and runs nothing.
        accountSteadiness.observe(status, at: now)
        applyShownAccount(now)
        scheduleAccountRetry(after: status)
        // Back after a sign-out or "sign in again": the mirror sets up and imports again, and until that import is in
        // the bolt isn't filled (George's Mac, 2026-11-11: it filled the instant the account came back, before
        // anything had been fetched).
        // Only after a definite "no": "could not determine" says nothing about the account, and no import follows it.
        if status == .available, let previous, blocking.contains(previous),
           ModelContainerFactory.isCloudKitEnabled, container != nil, !isOnEngine {
            sessionGate.begin(at: now)
            if Self.checksRecords { recordCheck.begin(at: now) }
        }
        stateChanged()
        guard status == .available else { return }
        container.fetchUserRecordID { [weak self] id, error in
            Task { @MainActor in
                guard let self else { return }
                guard let name = id?.recordName else {
                    self.write(.account, "Fetching the iCloud user failed", level: .error,
                                        fields: error.map { SyncLogFormat.errorFields($0) } ?? [:])
                    return
                }
                self.accountIdentified(self.accountWatch.identify(userRecordName: name))
            }
        }
    }

    /// Publishes the steadied account status (`accountStatus`) and runs what its change asks for (`AccountWatch.change`:
    /// the signed-out banner, the sign-out clean-up, forgetting the account for this session). Sleeps until the
    /// steadiness's next deadline, when a status waiting out its window shows.
    private func applyShownAccount(_ now: Date) {
        accountSteadyTimer?.cancel()
        accountSteadyTimer = nil
        if let next = accountSteadiness.nextDeadline(after: now) {
            let delay = max(0.01, next.timeIntervalSince(now)) + 0.02
            accountSteadyTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(50))
                guard !Task.isCancelled, let self else { return }
                let now = Date()
                self.accountSteadiness.tick(now)
                self.applyShownAccount(now)
                self.stateChanged()
            }
        }
        guard let shown = accountSteadiness.shown, shown != accountStatus else { return }
        let previous = accountStatus ?? accountWatch.lastStatus
        // A change of what Settings shows during the session (the launch's first answer is logged above).
        if let before = accountStatus {
            write(.account, "Settings shows the account as \(Self.describe(shown)) (was \(Self.describe(before)))", level: .notice)
        }
        accountStatus = shown
        if shown == .available { signedOutDismissed = false }
        let change = accountWatch.change(from: previous, to: shown, shown: accountNotice, signedOutDismissed: signedOutDismissed)
        setNotice(change.notice)
        if change.forgetsAccount { accountKey = nil }
        // Signed out (now, or while the app was closed): the reminders name tasks the purge took away. On the engine
        // nothing leaves at a sign-out (round 33, brief 165), so the reminders of tasks still here stay too.
        if change.signsOut, !isOnEngine {
            Task { await AccountSwitch.handleSignOut() }
        }
    }

    /// The signed-in account is known (hashed). A different one than last time: the banner, and this
    /// device's local state of the previous account cleared (`AccountSwitch`).
    private func accountIdentified(_ identity: AccountWatch.Identity) {
        accountKey = identity.account
        guard identity.isSwitch, let previous = identity.previous else { return }
        setNotice(.switched)
        // On HITList's own engine the engine's backup before the switch sets the backups aside, in its order (brief
        // 160): this one does the rest.
        let onEngine = isOnEngine
        Task { await AccountSwitch.handleSwitch(from: previous, to: identity.account, setsAsideBackups: !onEngine) }
    }

    // MARK: - Network

    /// The network was known to be gone and is there again. The first path of a launch (`was` nil) is not a return.
    nonisolated static func networkCameBack(was: Bool?, is online: Bool) -> Bool {
        was == false && online
    }

    /// What a report of the network path is to the engine.
    enum PathNews: Equatable, Sendable {
        case none
        /// It was gone (`networkCameBack`).
        case returned
        /// There all along, and over something else now: Wi-Fi to cellular, a VPN on or off, a Wi-Fi the system calls
        /// expensive. A request on its way over the old one may never be answered (round 45).
        case another
    }

    /// The first path of a launch (`was` nil) is no news: the engine's start syncs by itself.
    nonisolated static func pathNews(was: Bool?, over old: String?, is online: Bool, over new: String) -> PathNews {
        if networkCameBack(was: was, is: online) { return .returned }
        return online && was == true && old != nil && old != new ? .another : .none
    }

    private func networkChanged(online: Bool, description: String, hasTunnel: Bool) {
        let news = Self.pathNews(was: isOnline, over: loggedNetwork, is: online, over: description)
        if self.hasTunnel != hasTunnel { self.hasTunnel = hasTunnel }
        if isOnline != online {
            isOnline = online
            stateChanged()
        }
        // On the engine nothing else hears of it: what waited goes now, and a request that hangs is given up.
        if isOnEngine {
            switch news {
            case .none: break
            case .returned: SyncEngine.shared?.networkReturned()
            case .another: SyncEngine.shared?.networkLives(.path)
            }
        }
        guard description != loggedNetwork else { return }
        let first = loggedNetwork == nil
        loggedNetwork = description
        write(.network, "Network \(description)", level: first ? .info : .notice)
        watch(.network(online: online, at: Date()))
    }

    /// "reachable via wifi", "reachable via wiredEthernet (expensive)", "unreachable".
    nonisolated static func describe(_ path: NWPath) -> String {
        guard path.status == .satisfied else {
            return path.status == .requiresConnection ? "unreachable (needs a connection)" : "unreachable"
        }
        let types: [(NWInterface.InterfaceType, String)] = [(.wifi, "wifi"), (.wiredEthernet, "wiredEthernet"),
                                                            (.cellular, "cellular"), (.loopback, "loopback"), (.other, "other")]
        let via = types.filter { path.usesInterfaceType($0.0) }.map(\.1)
        var text = "reachable" + (via.isEmpty ? "" : " via \(via.joined(separator: "+"))")
        var flags: [String] = []
        if path.isExpensive { flags.append("expensive") }
        if path.isConstrained { flags.append("constrained") }
        if SyncPlace.isTunnel(path) { flags.append("tunnel") }
        if !flags.isEmpty { text += " (\(flags.joined(separator: ", ")))" }
        return text
    }

    // MARK: - Pushes

    /// How a wait for the next import ended.
    enum ImportOutcome: Equatable, Sendable { case succeeded, failed, timedOut }

    /// The iOS push handler's wait (`ImportWaiter`, in SyncAppDelegate.swift).
    @ObservationIgnored let importWaiter = ImportWaiter()
    /// For Settings → Details: "registered", "failed: <reason>", or nil before either happened.
    private(set) var pushRegistration: String?

    /// From the app delegate's launch. It deliberately doesn't ask `isRegisteredForRemoteNotifications`: that
    /// is a synchronous call to the push service, which on a cold boot answered after 25 s and held the first
    /// frame that long (iOS's launch watchdog kills an app at about 20 s). Whether registration worked arrives
    /// with the token (`pushRegistered(tokenBytes:)`) or its error.
    func pushLaunchState(launchedByPush: Bool) {
        var fields = ["aps": SyncEnvironment.current.push ?? "unknown"]
        if launchedByPush { fields["launchedBy"] = "push" }
        write(.push, "Registering for remote notifications at launch", fields: fields)
    }

    func pushRegistered(tokenBytes: Int) {
        pushRegistration = "registered"
        write(.push, "Registered for remote notifications", level: .notice,
              fields: ["token": "\(tokenBytes) bytes", "aps": SyncEnvironment.current.push ?? "unknown"])
    }

    func pushRegistrationFailed(_ error: Error) {
        pushRegistration = "failed: \(SyncState.shortReason(for: error))"
        write(.push, "Remote notification registration failed: \(SyncState.shortReason(for: error))", level: .error,
              fields: SyncLogFormat.errorFields(error))
    }

    /// A push arrived through the app delegate. `appState` is "active", "inactive" or "background".
    /// A CloudKit push for this container starts the watchdog's 5-second import clock; an iOS app woken
    /// in the background is running again for as long as the push handler holds it.
    func pushReceived(_ userInfo: [AnyHashable: Any], appState: String) {
        let push = SyncPush(userInfo: userInfo)
        var fields = push.fields
        fields["app"] = appState
        write(.push, "Push received: \(push.summary)", fields: fields)
        guard push.isCloudKit, ModelContainerFactory.isCloudKitEnabled else { return }
        let now = Date()
        #if os(iOS)
        if appState == "background" { watch(.resumed(at: now)) }
        watch(.push(at: now, inBackground: appState == "background"))
        #else
        watch(.push(at: now))
        #endif
    }

    /// The iOS push handler is done: an app still in the background is suspended again.
    func pushHandled(stillInBackground: Bool) {
        #if os(iOS)
        if stillInBackground { watch(.suspended(at: Date())) }
        #endif
    }

    /// Waits for the import that answers a push received at `pushAt`, or `timeout`: at once when one
    /// already finished after the push arrived (or started just before it). The iOS background push
    /// handler holds the system's completion handler until then, so the app isn't suspended mid-import
    /// and isn't kept awake once the import is done.
    func nextImport(after pushAt: Date, within timeout: Duration) async -> ImportOutcome {
        await importWaiter.next(after: pushAt, within: timeout)
    }

    // MARK: - Saves

    /// The task store's entity names ("TaskItem", "Project", …): the only saves CloudKit mirrors.
    nonisolated static let syncedEntityNames: Set<String> = Set(HITListSchema.schema.entities.map(\.name))

    /// What one local save changed: counts by kind of change and by entity. Pure over the
    /// `ModelContext.didSave` userInfo.
    struct SaveSummary: Equatable, Sendable {
        var inserted = 0
        var updated = 0
        var deleted = 0
        var entities: [String: Int] = [:]
        var total: Int { inserted + updated + deleted }

        init(inserted: Int = 0, updated: Int = 0, deleted: Int = 0, entities: [String: Int] = [:]) {
            self.inserted = inserted
            self.updated = updated
            self.deleted = deleted
            self.entities = entities
        }

        /// `only`: count just these entities (`syncedEntityNames`); nil counts every entity in the notification.
        init(userInfo: [AnyHashable: Any]?, only entityNames: Set<String>? = nil) {
            func ids(_ key: ModelContext.NotificationKey) -> [PersistentIdentifier] {
                // Observed as an array; the documentation says a set. Either is read, as `SyncSaveHints` does: a set
                // read as nothing would leave the bolt and the watchdog blind to every local save.
                let value = userInfo?[key.rawValue]
                let all = value as? [PersistentIdentifier] ?? (value as? Set<PersistentIdentifier>).map { Array($0) } ?? []
                guard let entityNames else { return all }
                return all.filter { entityNames.contains($0.entityName) }
            }
            let inserted = ids(.insertedIdentifiers), updated = ids(.updatedIdentifiers), deleted = ids(.deletedIdentifiers)
            self.inserted = inserted.count
            self.updated = updated.count
            self.deleted = deleted.count
            for id in inserted + updated + deleted { entities[id.entityName, default: 0] += 1 }
        }

        mutating func add(_ other: SaveSummary) {
            inserted += other.inserted
            updated += other.updated
            deleted += other.deleted
            entities.merge(other.entities, uniquingKeysWith: +)
        }

        /// "1 inserted, 2 updated".
        var text: String {
            let parts = [(inserted, "inserted"), (updated, "updated"), (deleted, "deleted")].filter { $0.0 > 0 }
            return parts.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
        }

        /// "TaskItem 2, Project 1".
        var entityText: String {
            entities.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
    }

    /// Saves gathered for one log line: typing into a task autosaves many times a second.
    private struct PendingSaves {
        var first: Date
        var last: Date
        var count: Int
        var summary: SaveSummary
    }

    @ObservationIgnored private var pendingSaves: PendingSaves?
    @ObservationIgnored private var saveFlush: Task<Void, Never>?
    /// The mirror's retries at once, one line per run (`SyncRetryBursts`), and the timer for a quiet run's line.
    @ObservationIgnored private var bursts = SyncRetryBursts()
    @ObservationIgnored private var burstTimer: Task<Void, Never>?
    /// Saves closer together than this share a log line (any other line written first flushes them).
    static let saveGathering: Duration = .seconds(1)

    private func localSaved(_ summary: SaveSummary, at: Date) {
        // Gathered into the log's line first, so a "waiting: offline" finding follows the save it is about.
        defer {
            if ModelContainerFactory.isCloudKitEnabled {
                watch(.localSave(at: at, records: summary.total))
                mirrorMoved(at)
            }
        }
        if var pending = pendingSaves {
            pending.count += 1
            pending.last = at
            pending.summary.add(summary)
            pendingSaves = pending
        } else {
            pendingSaves = PendingSaves(first: at, last: at, count: 1, summary: summary)
        }
        saveFlush?.cancel()
        saveFlush = Task { [weak self] in
            try? await Task.sleep(for: Self.saveGathering)
            guard !Task.isCancelled else { return }
            self?.flushSaves()
        }
    }

    /// Writes the gathered saves as one line, dated at the first.
    private func flushSaves() {
        guard let pending = pendingSaves else { return }
        pendingSaves = nil
        saveFlush?.cancel()
        saveFlush = nil
        var message = pending.count == 1 ? "Local save" : "\(pending.count) local saves"
        message += ": \(pending.summary.text)"
        if !ModelContainerFactory.isCloudKitEnabled, !isOnEngine { message += " (local only, not synced)" }
        var fields = ["entities": pending.summary.entityText]
        if pending.count > 1 { fields["over"] = SyncLogFormat.duration(pending.last.timeIntervalSince(pending.first)) }
        syncLog.record(.save, message, date: pending.first, fields: fields)
    }

    /// Every line the monitor writes goes through here, after any saves still being gathered, so the
    /// log keeps the order things happened in.
    @discardableResult
    func write(_ kind: SyncLogEntry.Kind, _ message: String, level: SyncLogEntry.Level = .info,
               fields: [String: String] = [:]) -> SyncLogEntry {
        flushSaves()
        return syncLog.record(kind, message, level: level, fields: fields)
    }

    // MARK: - Events

    /// An input of the state changed (an event, the account, the network, a stall): logs the raw state once per
    /// change ("Synced …" counts as one state whatever its time), feeds the steadiness and publishes what the marks
    /// show.
    private func stateChanged() {
        if isOnEngine {
            engineChanged()
            return
        }
        let now = Date()
        let raw = rawState
        let key = raw.isSynced ? "synced" : raw.summary()
        if key != loggedState {
            loggedState = key
            Self.log.notice("Sync state: \(raw.summary(), privacy: .public)")
        }
        if let note = troubleTracker.observe(raw, at: now) {
            write(.note, note.message, level: .notice, fields: note.fields)
        }
        steadiness.observe(raw, at: now)
        // Trouble the mirror reported has cleared: what happened to the records meanwhile is unknown.
        if rawShowedTrouble, !raw.showsTrouble { recordCheck.troubleCleared(at: now) }
        rawShowedTrouble = raw.showsTrouble
        publishShown(now)
    }

    /// Publishes what the steadiness shows, held to the session gate (`SyncSessionGate`), as `state`; writes each
    /// change of look or words to the sync log ("Marks show: …", rare by design, so the log says what the person saw);
    /// and sleeps until the steadiness's next deadline (the gate keeps one of its own, `publishGate`).
    private func publishShown(_ now: Date) {
        // The steadiness, the session gate and the record check are the mirror's: none runs on HITList's own engine.
        if isOnEngine {
            stopMirrorTimers()
            return
        }
        if let shown = steadiness.shown, shown != shownState {
            shownState = shown
        }
        publishGate(now)
        steadyTimer?.cancel()
        guard let next = steadiness.nextDeadline(after: now) else {
            steadyTimer = nil
            return
        }
        let delay = max(0.01, next.timeIntervalSince(now)) + 0.02
        steadyTimer = Task { @MainActor [weak self] in
            // A window's end is a promise ("shows after 30 s"): keep the system's timer leeway small.
            try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(50))
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            self.steadiness.tick(now)
            self.publishShown(now)
        }
    }

    // MARK: - HITList's own engine (round 28)

    /// This launch syncs on HITList's own engine (`SyncEngineBoard`, written by the side that runs it): the marks come
    /// from the engine's exact status by one pure function (`SyncEngineMarks.state`), and none of the instruments built
    /// round the mirror runs or arms a timer (the steadiness, the session gate, the record check, the watchdog). Every
    /// released build runs the mirror, where this is false and everything above is as it was.
    var isOnEngine: Bool { SyncEngineBoard.shared.engine == .own }

    /// What the marks showed on the engine when last looked at, for the log's line per change and the bolt's "good to
    /// go"; nil on the mirror.
    @ObservationIgnored private var engineState: SyncState?
    /// Moves on when the marks change with nothing on the board changing (the error's moment): views reading `state`
    /// draw again.
    private(set) var engineTick = 0
    /// When the engine's current sync error (`SyncEngineMarks.syncError`) was first seen; nil while there is none.
    @ObservationIgnored private var engineErrorSince: Date?
    /// Its one timer, armed for the sooner of two moments and cancelled when neither is pending: "will keep trying"
    /// giving way to the error's own words, and the steadiness's next deadline.
    @ObservationIgnored private var engineErrorTimer: Task<Void, Never>?
    /// What a session's ordinary work shows on the engine: nothing (`SyncEngineSteadiness`, round 35).
    @ObservationIgnored private var engineSteady = SyncEngineSteadiness(at: Date())
    @ObservationIgnored private var wasOnEngine = false

    /// The marks for the board's status now (pure: `SyncEngineMarks.state`).
    private func engineMarks(now: Date) -> SyncState {
        var account = rawAccountStatus
        #if DEBUG
        // The demo's made-up status stands for the whole picture: a simulator with no iCloud account still shows it.
        if SyncEngineDemo.requested != nil { account = nil }
        #endif
        return SyncEngineMarks.state(status: SyncEngineBoard.shared.status, account: account, isOnline: isOnline ?? true,
                                     errorSince: engineErrorSince, nextTry: SyncEngineBoard.shared.nextTry, now: now)
    }

    /// What the board's status is about (pure: `SyncEngineMarks.activity`).
    private func engineActivity(now: Date) -> SyncEngineSteadiness.Activity {
        var account = rawAccountStatus
        #if DEBUG
        if SyncEngineDemo.requested != nil { account = nil }
        #endif
        return SyncEngineMarks.activity(status: SyncEngineBoard.shared.status, account: account, isOnline: isOnline ?? true)
    }

    /// Watches the board for a change of engine or status, once per change (Observation: nothing polls).
    private func observeBoard() {
        withObservationTracking {
            let board = SyncEngineBoard.shared
            _ = board.engine
            _ = board.status
            _ = board.nextTry
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.boardChanged()
                self?.observeBoard()
            }
        }
    }

    private func boardChanged() {
        // On the mirror a write to the board (the launch saying `.mirror`) changes nothing here: the mirror's marks run
        // only on the mirror's own signals, as before the engine existed.
        guard isOnEngine || wasOnEngine else { return }
        if isOnEngine != wasOnEngine {
            wasOnEngine = isOnEngine
            if isOnEngine {
                // What the mirror's instruments had armed or shown describes a sync that is not this one.
                stopMirrorTimers()
                watchdogTimer?.cancel()
                watchdogTimer = nil
                if isChecking { isChecking = false }
                if stall != nil { stall = nil }
                if stalledSince != nil { stalledSince = nil }
                if recordDifference != nil { recordDifference = nil }
                if recordDifferenceIsStuck { recordDifferenceIsStuck = false }
                write(.note, "Sync runs on HITList's own engine this launch", level: .notice)
            } else {
                engineState = nil
                engineErrorSince = nil
                engineErrorTimer?.cancel()
                engineErrorTimer = nil
                engineSteady = SyncEngineSteadiness(at: Date())
            }
        }
        stateChanged()
    }

    private func stopMirrorTimers() {
        steadyTimer?.cancel()
        steadyTimer = nil
        gateTimer?.cancel()
        gateTimer = nil
        recordTimer?.cancel()
        recordTimer = nil
    }

    /// The board's status, the account or the network changed (or the error's moment came): the marks again, a line in
    /// the log per change of look or words, and the bolt's "good to go" when it fills.
    private func engineChanged() {
        let now = Date()
        let status = SyncEngineBoard.shared.status
        let error = status.flatMap(SyncEngineMarks.syncError)
        if error == nil { engineErrorSince = nil } else if engineErrorSince == nil { engineErrorSince = now }
        let raw = engineMarks(now: now)
        let activity = engineActivity(now: now)
        engineSteady.note(activity, at: now)
        let next = engineShown(raw, activity, at: now)
        let wasSynced = engineState?.isSynced ?? false
        if next != engineState {
            // What is shown moved with nothing on the board moving (a deadline, a new session): draw again.
            if engineState != nil { engineTick &+= 1 }
            engineState = next
        }
        // The bolt fills: the moment its "good to go" may play (`BoltStrikeGate` decides whether it does). Not when it
        // fills at the end of a session's grace, with no sync behind it: nothing was confirmed, and the strike armed
        // for this fill is spent.
        if next.isSynced, !wasSynced {
            if engineSteady.filledWithoutASync { filledQuietlyAt = now } else { confirmedAt = now }
        }
        let key = "engine \(SyncSteadiness.kind(next))"
        if key != loggedMarks {
            loggedMarks = key
            write(.note, "Marks show: \(statusWords(now: now))")
        }
        engineErrorTimer?.cancel()
        engineErrorTimer = nil
        // One sleep, to the sooner of the error's own words and the steadiness's deadline; none when neither waits.
        var wake = engineSteady.nextDeadline(activity, after: now)
        if let since = engineErrorSince, case .retrying = raw {
            let words = since.addingTimeInterval(SyncEngineMarks.errorWordsAfter)
            wake = wake.map { min($0, words) } ?? words
        }
        if let wake {
            let delay = max(0.01, wake.timeIntervalSince(now)) + 0.02
            engineErrorTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                self.engineTick &+= 1
                self.engineChanged()
            }
        }
    }

    // MARK: - The session gate (0.9.10)

    /// Holds the steadied state to the session gate, publishes it, logs a change of look or words once, and wakes once
    /// more at the gate's own deadline (a minute of silence after a launch), if it has one. Nothing else wakes it:
    /// no timer runs while the marks are at rest.
    private func publishGate(_ now: Date) {
        sessionGate.block(isBlocked, at: now)
        recordCheck.block(isBlocked)
        let waiting = sessionGate.isWaiting || recordCheck.isChecking
        if waiting != isChecking { isChecking = waiting }
        let shown = shownState ?? rawState
        var gated = sessionGate.gate(shown, inFlight: isSyncing, at: now)
        // Then the records: never "synced" until a fresh read of iCloud found the same ones here.
        gated = recordCheck.gate(gated, at: now)
        #if DEBUG
        // A replay (`-syncReplay`) runs with sync off: its states stand as they are, to record the looks.
        if SyncReplayPlayer.shared.state != nil { gated = shown }
        #endif
        if !ModelContainerFactory.isCloudKitEnabled { gated = shown }
        if gated != displayState { displayState = gated }
        // One line per change of look or of what the words are about, never per tick ("3 min ago" ages).
        let key = "\(SyncSteadiness.kind(gated)) \(waiting ? "waiting" : "")"
        if key != loggedMarks {
            loggedMarks = key
            write(.note, "Marks show: \(statusWords(now: now))")
        }
        publishRecordDifference(now)
        driveRecordCheck(now)
        gateTimer?.cancel()
        gateTimer = nil
        guard let deadline = sessionGate.nextDeadline(after: now) else { return }
        let delay = max(0.01, deadline.timeIntervalSince(now)) + 0.02
        gateTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.publishGate(Date())
        }
    }

    // MARK: - The record check (0.9.11)

    /// Whether this launch compares records at all: with CloudKit on, on a real store, outside the tests (hosted
    /// tests share the installed app's account on the Mac and must ask iCloud nothing).
    static var checksRecords: Bool {
        ModelContainerFactory.isCloudKitEnabled && !ModelContainerFactory.isRunningInMemory && !SyncAppDelegateSupport.isTesting
    }

    /// Nothing about the records stands in the way of a filled bolt: no check this launch (sync off, a test), the two
    /// found the same, or the check given up on (iCloud wouldn't answer its reads).
    private var recordsAllowAFilledBolt: Bool {
        guard recordCheck.hasBegun, !recordCheck.hasGivenUp else { return true }
        if case .agrees = recordCheck.verdict { return true }
        return false
    }

    /// The mirror started or ended an event, or the app saved something: a read waits until it is quiet again, and
    /// one that was running describes a moment that is gone.
    private func mirrorMoved(_ now: Date) {
        guard recordCheck.hasBegun, !isOnEngine else { return }
        recordCheck.mirror(busy: !inFlight.isEmpty || watchdog.waitingSaves > 0, at: now)
        driveRecordCheck(now)
    }

    /// Starts a read when one is due, and sleeps once until the check's next moment (a read becoming due, a
    /// difference turning from waiting to trouble). Nothing is armed while nothing is wanted.
    private func driveRecordCheck(_ now: Date) {
        guard recordCheck.hasBegun, !isOnEngine else { return }
        // The mirror may have gone quiet without an event of its own (a save's export covered it).
        let busy = !inFlight.isEmpty || watchdog.waitingSaves > 0
        if busy != recordCheck.isBusy { recordCheck.mirror(busy: busy, at: recordCheck.lastActivityAt ?? now) }
        if recordCheck.shouldRead(at: now) { startRecordRead(now) }
        recordTimer?.cancel()
        recordTimer = nil
        guard let deadline = recordCheck.nextDeadline(after: now) else { return }
        let delay = max(0.01, deadline.timeIntervalSince(now)) + 0.02
        recordTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(200))
            guard !Task.isCancelled, let self else { return }
            self.publishGate(Date())
        }
    }

    private func startRecordRead(_ now: Date) {
        guard let container else { return }
        recordCheck.started(at: now)
        let reader = recordReader
        recordRead = Task { @MainActor [weak self] in
            let compared = await SyncAudit.compare(container: container, reader: reader, timeout: SyncAudit.checkTimeout,
                                                   whole: true)
            guard !Task.isCancelled, let self else { return }
            self.recordReadEnded(compared)
        }
    }

    private func recordReadEnded(_ compared: SyncAudit.Compared) {
        let now = Date()
        switch compared {
        case .failed(let reason):
            recordCheck.failed(at: now)
            let again = recordCheck.wantedAt.map { "again in \(SyncLogFormat.duration($0.timeIntervalSince(now)))" }
                ?? "the bolt follows iCloud's own reports until something asks again"
            write(.note, "Record check: iCloud didn't answer (\(reason)); \(again)", level: .notice,
                  fields: ["attempt": "\(recordCheck.failures)"])
        case .compared(let comparison):
            let wasTainted = recordCheck.isTainted
            let before = recordCheck.verdict
            let found = SyncRecordCheck.Difference(comparison.result)
            recordCheck.finished(found.isEmpty ? nil : found, at: now)
            logRecordCheck(comparison, tainted: wasTainted, before: before)
            // The two were just found the same for the first time this session, or again after differing: the bolt
            // fills now, and this is the moment its "good to go" may play.
            if case .agrees = recordCheck.verdict, !sessionGate.isWaiting {
                if case .agrees = before {} else { confirmedAt = now }
            }
        }
        let since = recordCheck.differingSince
        let key = Self.syncTimeKey(Self.differingSinceKey)
        if since != AppGroup.defaults.object(forKey: key) as? Date {
            if let since { AppGroup.defaults.set(since, forKey: key) } else { AppGroup.defaults.removeObject(forKey: key) }
        }
        publishGate(now)
    }

    /// One line per read that says something new: the first agreement of a session, a difference seen, a difference
    /// believed, a difference gone. Counts, short hashes and times only (`SyncComparison.logFields`).
    private func logRecordCheck(_ comparison: SyncAudit.Comparison, tainted: Bool, before: SyncRecordCheck.Verdict) {
        var fields = SyncComparison.logFields(comparison.result)
        fields["records"] = "\(comparison.recordsRead)"
        fields["duration"] = SyncLogFormat.duration(comparison.duration)
        if comparison.zoneMissing { fields["zone"] = "missing" }
        let summary = SyncComparison.differenceSummary(comparison.result)
        if tainted {
            write(.note, "Record check: sync was busy during the read; reading again once it is quiet", fields: fields)
            return
        }
        switch recordCheck.verdict {
        case .agrees:
            if case .agrees = before {
                write(.note, "Record check: this device and iCloud still agree", fields: fields)
            } else {
                write(.note, "Record check: this device and iCloud agree", level: .notice, fields: fields)
            }
        case .differs:
            let level: SyncLogEntry.Level = before == recordCheck.verdict ? .info : .notice
            write(.note, "Record check: this device and iCloud differ (\(summary))", level: level, fields: fields)
        case .unknown:
            write(.note, "Record check: a difference (\(summary)); reading again before believing it", fields: fields)
        }
        if case .agrees = before, recordCheck.suspect != nil {
            write(.note, "Record check: a difference since the last read (\(summary)); reading again before believing it",
                  fields: fields)
        }
    }

    /// What Settings shows under the status line.
    private func publishRecordDifference(_ now: Date) {
        var difference: SyncRecordCheck.Difference?
        if case .differs(let found, _) = recordCheck.verdict { difference = found }
        if difference != recordDifference { recordDifference = difference }
        let stuck = difference != nil && recordCheck.isStuck(at: now)
        if stuck != recordDifferenceIsStuck { recordDifferenceIsStuck = stuck }
    }

    /// Check iCloud… finished, or one of its repairs was made: the bolt's own comparison runs again.
    func recordCheckAsked() {
        let now = Date()
        recordCheck.asked(at: now)
        driveRecordCheck(now)
    }

    /// Check iCloud…'s "Send to iCloud" saved records again for the mirror to send: the difference is drawn as
    /// waiting while the export runs, and the export's end prompts the comparison at once.
    func recordsSentAgain() {
        recordCheck.resent(at: Date())
    }

    #if DEBUG
    /// Tests: the check as it stands.
    var recordCheckForTests: SyncRecordCheck { recordCheck }
    /// Tests: the board changed. The app hears of it through `observeBoard`, which a hosted test never starts.
    func boardChangedForTests() { boardChanged() }
    #endif

    /// Nothing can sync at all right now, known without asking: no network, or no usable iCloud account. "Could not
    /// determine" and "not checked yet" don't count: the mirror's own events say how that went.
    private var isBlocked: Bool {
        if isOnline == false { return true }
        switch rawAccountStatus {
        case .noAccount?, .restricted?, .temporarilyUnavailable?: return true
        default: return false
        }
    }

    /// 0.9.4 to 0.9.9 kept a copy of iCloud's record index for brief 95's beats, and the time of their last
    /// confirmation. Nothing reads either now: both go, once.
    private func forgetBeats() {
        // Hosted tests share the installed app's containers on the Mac: they leave both alone.
        guard !SyncAppDelegateSupport.isTesting else { return }
        AppGroup.defaults.removeObject(forKey: Self.syncTimeKey(Self.lastConfirmedKey))
        let index = ICloudZoneIndex.retiredFileURL()
        if FileManager.default.fileExists(atPath: index.path) { try? FileManager.default.removeItem(at: index) }
    }

    /// Waits until an export that started at or after `date` has finished well (one the save just made goes out with),
    /// or `seconds` pass. For the audit's "Send to iCloud", which then checks whether it arrived.
    func waitForExport(startedAfter date: Date, within seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        let slack = SyncWatchdog.Rules().exportSlack
        while Date() < deadline {
            if let started = lastExportStartedAt, started >= date.addingTimeInterval(-slack) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    // MARK: - Evidence (brief 95, Part 2)

    /// The first import after the account's status changed also gets the store's counts.
    @ObservationIgnored private var countAfterNextImport: String?

    /// Writes how many records of each kind this device's store holds, and why now: at launch, at each change of the
    /// account's status, and after the first import that follows one. A purge at a sign-out, or an import after a
    /// sign-in that brought back less than was there, then shows in the sync log by itself (George's two devices of
    /// 2026-11-11 could not say). Counts only, read on a context of its own.
    private func logStoreCounts(_ why: String) {
        guard let container, !ModelContainerFactory.isRunningInMemory else { return }
        Task { @MainActor [weak self] in
            guard let snapshot = try? await StoreInventory.read(container) else { return }
            var counts: [String: SyncComparison.Count] = [:]
            for record in snapshot.records { counts[record.entity, default: SyncComparison.Count()].here += 1 }
            let text = SyncComparison.countsText(counts, side: \.here)
            self?.write(.note, "This device's store holds \(text) (\(why))", fields: ["records": "\(snapshot.records.count)"])
        }
    }

    private func setNotice(_ notice: AccountWatch.Notice?) {
        guard notice != accountNotice else { return }
        write(.account, "Account banner: \(notice.map { "\($0)" } ?? "hidden")", level: .notice)
        accountNotice = notice
    }

    /// Event lines through `SyncRetryBursts`: each at its own time, after any saves still being gathered; and a timer
    /// for the line of a run of retries that has gone quiet.
    private func writeEventLines(_ lines: [SyncRetryBursts.Line]) {
        for line in lines {
            flushSaves()
            syncLog.record(.event, line.message, level: line.level, date: line.date, fields: line.fields)
        }
        burstTimer?.cancel()
        burstTimer = nil
        guard let deadline = bursts.deadline else { return }
        burstTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0.01, deadline.timeIntervalSinceNow) + 0.05))
            guard !Task.isCancelled, let self else { return }
            self.writeEventLines(self.bursts.expire(now: Date()))
        }
    }

    private func record(_ event: NSPersistentCloudKitContainer.Event) {
        let type = SyncEventType(event.type)
        let shortID = String(event.identifier.uuidString.prefix(8))
        guard let end = event.endDate else {
            inFlight[event.identifier] = event.startDate
            if event.type == .import { inFlightImports.insert(event.identifier) }
            let started = Date()
            writeEventLines(bursts.started(event.identifier, type: type, at: started,
                                           line: SyncRetryBursts.Line(date: started, message: "\(type.title) started",
                                                                      level: .info, fields: ["id": shortID])))
            watch(.eventStarted(id: event.identifier, type: type, at: event.startDate))
            mirrorMoved(started)
            return
        }
        inFlight[event.identifier] = nil
        inFlightImports.remove(event.identifier)
        if event.type == .import, !importEndedThisLaunch { importEndedThisLaunch = true }
        // The watchdog first: an export's line carries how long after the save it finished ("afterSave"),
        // and its other findings (late, recovered) follow the event's line.
        let failed = event.error != nil || !event.succeeded
        let findings = watch(.eventEnded(id: event.identifier, type: type, startedAt: event.startDate, succeeded: !failed,
                                         error: event.error.map { SyncState.shortReason(for: $0) }, at: end), log: false)
        defer { writeFindings(findings) }
        let phase: Phase
        switch event.type {
        case .setup: phase = .setup
        case .import: phase = .importing
        case .export: phase = .exporting
        @unknown default: phase = .setup
        }
        let now = Date()
        let duration = SyncLogFormat.duration(end.timeIntervalSince(event.startDate))
        var fields = ["id": shortID, "duration": duration]
        for case let .exportOnTime(latency, saves) in findings {
            fields["afterSave"] = SyncLogFormat.duration(latency)
            if saves > 1 { fields["saves"] = "\(saves)" }
        }
        if failed {
            let error = event.error ?? NSError(domain: "HITList.sync", code: 0,
                                               userInfo: [NSLocalizedDescriptionKey: "ended without success or an error"])
            let ns = error as NSError
            var parts = ["\(phase.rawValue) failed: \(ns.domain) \(ns.code)", ns.localizedDescription]
            if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
                parts.append("underlying: \(underlying.domain) \(underlying.code) \(underlying.localizedDescription)")
            }
            for key in ["CKErrorDescription", "ServerErrorDescription", "CKRetryAfter", "NSDebugDescription"] {
                if let v = ns.userInfo[key] { parts.append("\(key)=\(v)") }
            }
            let text = parts.joined(separator: " · ")
            let reason = SyncState.shortReason(for: error)
            lastErrorDetail = text
            lastErrorReason = reason
            lastErrorAt = now
            fields.merge(SyncLogFormat.errorFields(error)) { $1 }
            // The mirror's own retries at once (brief 95: 56 in 1.1 s on George's iPhone) share one line per run.
            let line = SyncRetryBursts.Line(date: Date(), message: "\(type.title) failed after \(duration): \(reason)",
                                            level: Self.isExpected(failureReason: reason, account: rawAccountStatus) ? .notice : .error,
                                            fields: fields)
            writeEventLines(bursts.failed(event.identifier, type: type, key: fields["ckError"] ?? fields["error"] ?? reason,
                                          reason: reason, at: line.date, line: line))
            if event.type == .import { importWaiter.importEnded(startedAt: event.startDate, at: end, outcome: .failed) }
        } else {
            switch event.type {
            case .import:
                lastImportAt = now
                AppGroup.defaults.set(now, forKey: Self.syncTimeKey(Self.lastImportKey))
            case .export:
                lastExportAt = now
                lastExportStartedAt = event.startDate
                AppGroup.defaults.set(now, forKey: Self.syncTimeKey(Self.lastExportKey))
            default:
                // A successful setup means CloudKit is reachable again; an older failure no longer applies.
                lastErrorReason = nil
                lastErrorAt = nil
            }
            if event.type == .import || event.type == .export {
                lastChangeAt = now
                lastChangePhase = phase
            }
            writeEventLines(bursts.finished(event.identifier, type: type, at: now,
                                            line: SyncRetryBursts.Line(date: Date(), message: "\(type.title) finished in \(duration)",
                                                                       level: .info, fields: fields)))
            // A good sync while iCloud last said the account was unavailable: it is back, so ask (at most every 10 s).
            if let account = rawAccountStatus, AccountSteadiness.isBlip(account),
               lastAccountCheck.map({ now.timeIntervalSince($0) >= 10 }) ?? true {
                refreshAccountStatus(force: true)
            }
            // The session's first import is in: from here the bolt may be filled, and each good exchange with iCloud
            // may play its "good to go" (`BoltStrikeGate` decides).
            if event.type == .import { sessionGate.imported(at: now) }
            // (Not while the records are unchecked or differ: "good to go" over a hollow bolt would be a lie. The
            // read that first finds them the same is the moment instead, `recordReadEnded`.)
            if event.type == .import || event.type == .export, !sessionGate.isWaiting, recordsAllowAFilledBolt {
                confirmedAt = now
            }
            if event.type == .import || event.type == .export {
                recordCheck.exchanged(imported: event.type == .import, at: now)
            }
            if event.type == .import, let why = countAfterNextImport {
                countAfterNextImport = nil
                logStoreCounts(why)
            }
            if event.type == .import {
                NotificationCenter.default.post(name: .cloudKitImportSucceeded, object: nil)
                importWaiter.importEnded(startedAt: event.startDate, at: end, outcome: .succeeded)
            }
            if event.type == .export { NotificationCenter.default.post(name: .cloudKitExportSucceeded, object: nil) }
        }
        mirrorMoved(now)
    }

    /// A failure that only says what is already known: "not signed in to iCloud" on a device with no
    /// usable account (the simulator, a signed-out Mac). It is logged as a notice, not an error.
    nonisolated static func isExpected(failureReason: String, account: CKAccountStatus?) -> Bool {
        failureReason == "not signed in to iCloud" && account != .available
    }

    static func describe(_ status: CKAccountStatus?) -> String {
        switch status {
        case .available: return "available"
        case .noAccount: return "no account"
        case .restricted: return "restricted"
        case .couldNotDetermine: return "could not determine"
        case .temporarilyUnavailable: return "temporarily unavailable"
        case nil: return "not checked yet"
        case let other?: return "unknown (\(other.rawValue))"
        }
    }
}

extension SyncEventType {
    init(_ type: NSPersistentCloudKitContainer.EventType) {
        switch type {
        case .setup: self = .setup
        case .import: self = .importing
        case .export: self = .exporting
        @unknown default: self = .setup
        }
    }
}

private func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

extension Notification.Name {
    /// Posted on the main actor after each successful CloudKit import.
    static let cloudKitImportSucceeded = Notification.Name("HITList.cloudKitImportSucceeded")
    /// Posted on the main actor after each successful CloudKit export (`CloudSyncMonitor.lastExportStartedAt`, brief 81).
    static let cloudKitExportSucceeded = Notification.Name("HITList.cloudKitExportSucceeded")
}
