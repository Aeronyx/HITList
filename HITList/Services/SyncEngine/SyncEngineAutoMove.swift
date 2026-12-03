import Foundation
import CloudKit
import OSLog
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif

/// The move to the new sync made by the app itself (round 33, brief 167; made fit for everyone in round 34;
/// `dev/SYNC-ENGINE.md` section 14, stage 6). George, 2026-11-18: "I'd even rather the update just automatically move
/// their tasks after we've confirmed the new engine is working. The less technical stuff my friends have to deal
/// with, the better", and that evening: "I also want it to force everyone to move over to the new sync engine so we
/// can settle this once and for all."
///
/// **On from 0.9.16** (`SyncEngineSwitch.movesByItself`), and it moves the first device of an account only after
/// George has said so (R0). With the constant false `Runner.start` returns before it reads, looks for or arms
/// anything (`SyncEngineAutoMoveTests` proves it). The rules, each with a test of its name:
///
/// - **R0 George's word.** One record in the public database of the engine's container (`SyncEngineRollout`, brief
///   170), asked when it is needed and again, at most every half hour, when the app comes forward (on a Mac, its own
///   activation: `listenForActivation`) or the mirror's state changes while the answer was not yes; and asked again
///   before a move made on a yes older than half an hour (round 39, brief 201), so a pause reaches a device that heard
///   "go" and then waited for its mirror. No record, a paused one, or no answer: no account starts to move. A move
///   already written finishes whatever the word says now (`SyncEngineMoveFinish` never reads it). This is how one
///   build reaches everyone and still lets George see the engine on his own devices first (he moves those by hand,
///   from the group "For troubleshooting", shown after seven taps on Settings → About → Version), and how he can stop
///   the accounts that have not started if a friend reports trouble.
/// - **R1 When.** Only on a launch on the mirror, with the mirror running on the store's own file, signed in, no move
///   waiting, no store reset waiting, never moved by itself before and never moved back by hand, and only once the
///   mirror has caught up in this launch: its bolt is filled, or its comparison found only what this device holds
///   and iCloud's earlier copy lacks (the engine sends that itself). What a device has not yet received from the
///   mirror would be left behind in the earlier sync's zone, so a device that still lacks something waits. **A
///   device whose mirror never catches up is not left on it alone for good**: seven days and three launches after
///   it was first ready, and once the mirror has ended an import in the launch at hand (it had its chance, and
///   what it lacks is counted), it moves with what it holds, and the sync log says how many records stay in the
///   earlier sync's zone (kept there, not deleted), or that nobody knows how many. Then the hand move's own steps
///   (`SyncEngine.move`): a backup that succeeded (an empty store moves with none), the preference written with the
///   Apple Account it was written under; rows that share an `id` are left for the engine to merge with the mirror off
///   (round 39, brief 201). It takes effect at the next launch, and
///   the app sees to that launch itself at the first quiet moment (`SyncEngineMoveFinish`). At most one try per
///   launch; a try that failed is written in the sync log and tried again at a later launch, never in a loop.
/// - **R2 A device follows its own account.** One look per launch on the mirror for the engine's zone in the
///   engine's container (one CloudKit call, no record read), and again no sooner than half an hour later when the
///   app comes forward. Found: another device of this account has moved, so this one moves as soon as R1 allows,
///   **whatever George's word says now** (a pause must never leave one person's devices on two syncs), and until it
///   has, the line says it is waiting to join and that until then what changes here reaches no other device. A
///   device on a build before this one cannot look, so the moved device says that the other devices need the
///   update.
/// - **Always a merge.** A device that moves keeps its own store and merges it with what the engine's zone holds
///   (`dev/SYNC-ENGINE.md` section 7). Round 33 had a third rule, by which a freshly installed device set its store
///   aside and took the engine's copy; the review of round 34 (brief 171) showed that the merge already does the
///   right thing with a stale copy (an item deleted on the engine since stays deleted, an item changed since keeps
///   the change), and that taking a copy could hide everything when the engine's zone was not yet whole. It is gone.
/// - **R4 Words.** One line, nothing to tap (`line`); the group "For troubleshooting", shown only where it was
///   revealed by the seven taps, stays as the way back. A move that waits and is cancelled there is the person's word
///   like a move back: the app never makes it again (the "stay" key). A move the app takes back because the Apple
///   Account changed before it finished (`SyncEngineMoveFinish.checkAccount`) is not: the app may make it again.
///
/// A Debug build runs none of this unless it is asked to (`-syncEngineAutoMove YES` on a side store): agents'
/// stores and a Development build's own would otherwise follow whatever zone a rehearsal left in iCloud's
/// Development side.
enum SyncEngineAutoMove {
    typealias Engine = SyncEngineBoard.Engine

    // MARK: - What a launch knows

    /// The result of the look for the engine's zone.
    enum ZoneLook: Equatable, Sendable {
        /// Not looked yet (or still looking).
        case notYet
        case found
        case absent
        /// The look could not be made (offline, iCloud busy): known as nothing.
        case unknown
    }

    /// George's word that every device may move (R0), as this launch knows it.
    enum Word: Equatable, Sendable {
        case notAsked
        /// The record is there and allows this build.
        case go
        /// No record, or one for a later build.
        case notYet
        case paused
        /// iCloud could not be asked (offline, busy, a field that cannot be read): known as no. (A record type not yet
        /// deployed in Production reads as `notYet`: the fetch by name finds no such record and a failed query adds
        /// nothing, `CloudKitRollout.answer`.)
        case unknown
    }

    struct Facts: Equatable, Sendable {
        /// `SyncEngineSwitch.movesByItself`, or a Debug side store's `-syncEngineAutoMove YES`.
        var isOn: Bool
        /// The engine this launch runs, and the store's preference (they differ while a move waits).
        var engine: Engine
        var preferred: Engine
        /// A Debug argument chose the engine: the preference says nothing.
        var byArgument = false
        var inMemory = false
        /// SwiftData's mirror runs on this launch (`ModelContainerFactory.isCloudKitEnabled`).
        var mirrorRunning = true
        var signedIn = true
        /// The mirror has caught up in this launch (`caughtUp(_:difference:)`).
        var caughtUp = false
        /// Seven days and three launches since this store was first ready to move and the mirror had not caught up.
        var waitedLongEnough = false
        /// The mirror has ended an import in this launch, well or badly: it had its chance, and what it found to
        /// differ is known. Patience never runs out before that (a launch is always behind at its start).
        var mirrorTriedThisLaunch = false
        var word: Word = .notAsked
        /// The word is a yes that is asked again before a move made on it (round 39, brief 201): one heard more than
        /// `askAgainAfter` ago or with the clock set back since, and one being asked again right now (brief 201's second
        /// review, finding 1). George's pause then reaches a device that heard "go" and waited for its mirror.
        var wordIsStale = false
        /// Settings → Reset local cache waits for the next launch.
        var resetWaiting = false
        /// This store was moved by itself before, or moved back by hand: never again by itself.
        var movedBefore = false
        var triedThisLaunch = false
        var zone: ZoneLook = .notYet
    }

    enum Why: String, Equatable, Sendable {
        case off, onEngine, moveWaiting, argument, inMemory, mirrorOff, movedBefore, triedThisLaunch
        case signedOut, resetWaiting, zoneNotLooked, wordNotAsked, notReleased, paused, wordUnknown, mirrorBehind
        /// Ready to move on a yes older than `askAgainAfter`: asked again first.
        case wordStale
    }

    enum Decision: Equatable, Sendable {
        /// Nothing this launch, whatever happens next.
        case never(Why)
        /// Not yet: asked again when the mirror's state changes, the app comes forward, the look or the word ends.
        case wait(Why)
        /// Move now.
        case move
    }

    // MARK: - The rules (pure)

    /// R0 to R2: what this launch should do.
    static func decide(_ f: Facts) -> Decision {
        guard f.isOn else { return .never(.off) }
        if f.engine == .own { return .never(.onEngine) }
        if f.byArgument { return .never(.argument) }
        if f.preferred == .own { return .never(.moveWaiting) }
        if f.inMemory { return .never(.inMemory) }
        if !f.mirrorRunning { return .never(.mirrorOff) }
        if f.movedBefore { return .never(.movedBefore) }
        if f.triedThisLaunch { return .never(.triedThisLaunch) }
        if !f.signedIn { return .wait(.signedOut) }
        if f.resetWaiting { return .wait(.resetWaiting) }
        // R2: the look comes first. A device whose account has already moved follows it, whatever the word says.
        if f.zone == .notYet { return .wait(.zoneNotLooked) }
        if f.zone != .found {
            // R0: the first device of an account waits for George's word.
            switch f.word {
            case .notAsked: return .wait(.wordNotAsked)
            case .notYet: return .wait(.notReleased)
            case .paused: return .wait(.paused)
            case .unknown: return .wait(.wordUnknown)
            case .go: break
            }
        }
        if !f.caughtUp, !(f.waitedLongEnough && f.mirrorTriedThisLaunch) { return .wait(.mirrorBehind) }
        // R0: a device that heard "go" and then waited for its mirror (hours, days on a Mac left open) asks again
        // before it moves, once that yes is older than half an hour: a pause given meanwhile then stops it (round 39,
        // brief 201). A device that follows its account (the zone found) needs no word, now as before.
        if f.zone != .found, f.wordIsStale { return .wait(.wordStale) }
        return .move
    }

    /// R0: whether this launch asks for George's word now. Once when it is first needed; again, no sooner than
    /// `askAgainAfter`, while the answer was not yes (the caller passes how long ago it asked); and again before a move
    /// on a yes older than that (`wordStale`).
    static func shouldAsk(_ f: Facts, sinceLastAsk: TimeInterval?) -> Bool {
        switch decide(f) {
        case .wait(.wordNotAsked), .wait(.wordStale): return true
        case .wait(.notReleased), .wait(.paused), .wait(.wordUnknown):
            guard let sinceLastAsk else { return true }
            return sinceLastAsk >= askAgainAfter
        default: return false
        }
    }

    /// R2: whether this launch looks for the engine's zone now. Once when nothing is known; again, no sooner than
    /// `askAgainAfter`, while the device still waits for the word (another of the account's devices may have moved
    /// meanwhile, by hand or because the word reached it first).
    static func shouldLook(_ f: Facts, sinceLastLook: TimeInterval?) -> Bool {
        switch decide(f) {
        case .wait(.zoneNotLooked): return true
        case .wait(.notReleased), .wait(.paused), .wait(.wordUnknown):
            guard let sinceLastLook else { return true }
            return sinceLastLook >= askAgainAfter
        default: return false
        }
    }

    /// How long before a "not yet" is asked again in one launch (a Mac stays open for weeks): events ask, never a timer.
    static let askAgainAfter: TimeInterval = 30 * 60

    /// Whether a yes this old is asked again before a move: half an hour or more, and **any age below zero** (brief
    /// 201's first review, finding 3): a clock set back further than the yes's age would otherwise keep it fresh for as
    /// long as it was set back, and a pause given meanwhile would not be heard. The wall clock stays the measure (the
    /// tests give their own, `Live.now`). What is left (brief 201's second readings): a clock set back by less than
    /// the yes's age makes the yes look that much younger, so it stands past the half hour by as much, and a pause
    /// given in that time is missed; a clock set forward only costs one more question.
    static func isStale(age: TimeInterval) -> Bool { age < 0 || age >= askAgainAfter }

    /// R1's patience: how long, and over how many launches, a device waits for a mirror that does not catch up.
    static let patience: TimeInterval = 7 * 86_400
    static let patientLaunches = 3
    static var patientDays: Int { Int(patience / 86_400) }

    static func waitedLongEnough(readySince: Date?, launches: Int, now: Date) -> Bool {
        guard let readySince else { return false }
        return now.timeIntervalSince(readySince) >= patience && launches >= patientLaunches
    }

    /// R1: the mirror has caught up when its bolt is filled, or when its comparison (two reads that agreed,
    /// `SyncRecordCheck`) found only what this device holds and iCloud's earlier copy lacks or holds older: the
    /// engine sends that itself. A record only iCloud holds, or holds newer, this device has not taken yet (a first
    /// download still running, or one the mirror never brought): moving now would leave it behind.
    static func caughtUp(_ state: SyncState, difference: SyncRecordCheck.Difference?) -> Bool {
        if state.isSynced { return true }
        guard case .differs = state, let difference, !difference.isEmpty else { return false }
        return leftBehind(difference) == 0
    }

    /// How many records only the earlier sync's iCloud holds, or holds newer: what a move now would leave there.
    static func leftBehind(_ difference: SyncRecordCheck.Difference?) -> Int {
        guard let difference else { return 0 }
        return difference.items.filter { $0.kind == .onlyThere || $0.kind == .newerThere }.count
    }

    // MARK: - The words (R4)

    /// Why this launch's try to move did not happen (`Runner.failedThisLaunch`): the copy kept before the new sync
    /// couldn't be saved (`SyncEngine.KeptCopyNotWritten`), or the backup before it (anything else the move throws),
    /// told apart where the backup's own error says the disk is full (`isDiskFull`).
    enum FailedTry: Sendable { case copy, backup, diskFull }

    /// The one line a person sees, or nil: while this device waits to join (another device moved), once the move is
    /// written and waits for the app to start again, and after this launch's try to move failed (brief 201's reviews:
    /// the first device of an account said nothing then, and one waiting to join said "once it's up to date", which it
    /// was). Which failure is said, and when, is the runner's (`Runner.failedShown`).
    static func line(zone: ZoneLook, moved: Bool, failed: FailedTry? = nil) -> String? {
        if moved { return movingLine }
        if zone == .found {
            switch failed {
            case .copy?: return keptCopyWaitingLine
            case .backup?: return backupWaitingLine
            case .diskFull?: return diskFullWaitingLine
            case nil: return waitingToJoinLine
            }
        }
        switch failed {
        case .copy?: return keptCopyFailedLine
        case .backup?: return backupFailedLine
        case .diskFull?: return diskFullFailedLine
        case nil: return nil
        }
    }

    /// What waiting to join costs (round 39, brief 201: a friend who could not find here what they made on the moved
    /// device made it again, and the two copies, with different ids, are never merged). The devices it does not reach
    /// are the ones on the new sync: a third device still on the earlier sync does see it (the second review).
    static let waitingCost = "Until then, what you change here doesn't reach your devices on the new sync."

    /// While this device waits to join (another of the account's devices has moved).
    static let waitingToJoinLine = "Waiting to join the new sync: HITList moves this device once it's up to date. " + waitingCost

    /// What to do when a try keeps failing for a reason the line cannot name (brief 201, round 2b: "Free some space"
    /// was a guess; on this file system a copy is a clone, and a full disk the least likely cause of a failed one).
    static let keepsHappening = "If this keeps happening, send the sync log."

    /// While this device waits to join and its last try stopped because the copy kept before the new sync couldn't be
    /// saved: it is up to date, so "once it's up to date" would be untrue (brief 201's first review, finding 6).
    static let keptCopyWaitingLine = "Waiting to join the new sync: HITList couldn't save a copy of your tasks before "
        + "moving this device; it tries again the next time it opens. " + keepsHappening + " " + waitingCost

    /// While this device waits to join and its last try stopped because the backup before it couldn't be saved.
    static let backupWaitingLine = "Waiting to join the new sync: HITList couldn't save a backup of your tasks before "
        + "moving this device; it tries again the next time it opens. " + keepsHappening + " " + waitingCost

    /// While this device waits to join and the backup's own error said the disk is full (`isDiskFull`).
    static let diskFullWaitingLine = "Waiting to join the new sync: there isn't enough space on this device to save a "
        + "backup of your tasks before moving it. Free some space; HITList tries again the next time it opens. " + waitingCost

    /// The first device of an account whose try to move failed (brief 201's second review, finding 3: it said nothing).
    /// Nothing of its account has moved yet, so it costs nothing to wait.
    static let keptCopyFailedLine = "HITList couldn't move this device to the new sync: it couldn't save a copy of your "
        + "tasks first. It tries again the next time it opens. " + keepsHappening
    static let backupFailedLine = "HITList couldn't move this device to the new sync: it couldn't save a backup of your "
        + "tasks first. It tries again the next time it opens. " + keepsHappening
    static let diskFullFailedLine = "HITList couldn't move this device to the new sync: there isn't enough space on it to "
        + "save a backup of your tasks first. Free some space; HITList tries again the next time it opens."

    /// Whether an error says itself that the disk is full (no space, or over a quota), here or in an error beneath it.
    static func isDiskFull(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) || error.code == Int(EDQUOT) { return true }
        guard let beneath = error.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
        return isDiskFull(beneath)
    }

    /// One full stop where an error's own words end, then the rest of a sentence (the sync log's "…couldn't be saved..
    /// HITList tries again", brief 201's second review).
    static func sentence(_ words: String) -> String { words.hasSuffix(".") ? words : words + "." }

    /// The sync log's line for a move made because R1's patience ran out: how many records only the earlier sync's
    /// iCloud holds stay there, or that nobody knows how many when no comparison of iCloud's records was believed in
    /// this launch (round 39, brief 201: the line said nothing then, which read as none).
    static func patienceLine(leftBehind: Int?) -> String {
        let head = "The earlier sync has not caught up in \(patientDays) days: moving with what this device holds"
        guard let leftBehind else {
            return head + "; how many records only the earlier sync's iCloud holds is not known (no comparison of iCloud's "
                + "records in this launch); any there stay there (kept, not deleted)"
        }
        return head + "; \(leftBehind) record(s) that only the earlier sync's iCloud holds stay there (kept, not deleted)"
    }

    /// While a written move waits: the app finishes it itself (`SyncEngineMoveFinish`), so the words name when.
    static var movingLine: String {
        #if os(macOS)
        return "Moving to the new sync: HITList finishes when you switch to another app. Nothing to do."
        #else
        return "Moving to the new sync: HITList finishes the next time you leave it. Nothing to do."
        #endif
    }

    /// Said on a device that moved by itself (the switch group, on the engine): a device on an older build cannot know.
    static let otherDevicesNote = "This device moved to the new sync by itself. Your other devices join it once they "
        + "run the latest HITList: update them soon, so a change made on one reaches the others."

    // MARK: - What a store remembers (App Group defaults, a key per store)

    static func movedAtKey(_ store: String) -> String { "syncEngine.autoMove.movedAt.\(store)" }
    static func stayKey(_ store: String) -> String { "syncEngine.autoMove.stay.\(store)" }
    static func failureKey(_ store: String) -> String { "syncEngine.autoMove.lastFailure.\(store)" }
    /// When this store was first ready to move but for a mirror that had not caught up, and how many launches since.
    static func readySinceKey(_ store: String) -> String { "syncEngine.autoMove.readySince.\(store)" }
    static func readyLaunchesKey(_ store: String) -> String { "syncEngine.autoMove.readyLaunches.\(store)" }

    static func movedBefore(store: String, defaults: UserDefaults) -> Bool {
        defaults.object(forKey: movedAtKey(store)) != nil || defaults.bool(forKey: stayKey(store))
    }

    static func movedByItself(store: String = ModelContainerFactory.storeName,
                              defaults: UserDefaults = AppGroup.defaults) -> Bool {
        defaults.object(forKey: movedAtKey(store)) != nil
    }

    /// Whether this process is a Debug build on a side store launched with `-syncEngineAutoMove YES`: the rehearsal's
    /// way to run the move by itself without the constant.
    static func debugAsked(storeName: String, isDebug: Bool, arguments: [String]) -> Bool {
        guard isDebug, storeName != ModelContainerFactory.mainStoreName,
              let index = arguments.lastIndex(of: "-syncEngineAutoMove"), arguments.indices.contains(index + 1) else { return false }
        return arguments[index + 1] == "YES"
    }

    /// Whether this launch runs the move by itself: every released build while the constant is true; a Debug build
    /// only where it was asked to (brief 172's finding 10: with the constant alone, every agent's side store on the
    /// mirror, and a Development build's own store, followed the zones the rehearsals left in Development).
    static func isOn(constant: Bool = SyncEngineSwitch.movesByItself, storeName: String = ModelContainerFactory.storeName,
                     isDebug: Bool = SyncEngineSwitch.isDebugBuild, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        (constant && !isDebug) || debugAsked(storeName: storeName, isDebug: isDebug, arguments: arguments)
    }
}

// MARK: - The look for the engine's zone

/// One question to iCloud: is the engine's zone there? A stand-in answers it in the tests.
protocol SyncEngineZoneLooking: Sendable {
    func zoneExists() async throws -> Bool
}

/// The look on CloudKit: the engine's container only, the zone's own record, never an item's.
struct CloudKitZoneLook: SyncEngineZoneLooking {
    let containerID: String
    let zoneName: String

    /// Offline, CloudKit may wait a long while before it gives up, and a look that never ends would keep this launch
    /// from asking anything else (a Mac opened at login before the network is up, then left open for weeks): the
    /// look gives up after `timeout` and is made again when the app next comes forward.
    static let timeout: TimeInterval = 30

    func zoneExists() async throws -> Bool {
        let database = CKContainer(identifier: containerID).privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
        let configuration = CKOperation.Configuration()
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        do {
            _ = try await database.configuredWith(configuration: configuration) { try await $0.recordZone(for: zoneID) }
            return true
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            return false
        }
    }
}

// MARK: - George's word

/// One question to iCloud: has George said that every device may move? A stand-in answers it in the tests. It never
/// throws: what cannot be asked is `.unknown`, which is a no.
protocol SyncEngineWordAsking: Sendable {
    func ask() async -> SyncEngineAutoMove.Word
}

/// The question on CloudKit: the one record of `SyncEngineRollout` (brief 170), which writes its own line in the
/// sync log for each answer.
struct CloudKitWord: SyncEngineWordAsking {
    func ask() async -> SyncEngineAutoMove.Word {
        let answer = await CloudKitRollout(log: { CloudSyncMonitor.shared.write(.note, $0) }).answer()
        switch answer {
        case .go: return .go
        case .notYet: return .notYet
        case .paused: return .paused
        case .unknown: return .unknown
        }
    }
}

// MARK: - The launch's side

extension SyncEngineAutoMove {
    /// What the app gives the runner: read afresh at each decision, so the tests give their own.
    struct Live {
        var engine: @MainActor () -> Engine = { SyncEngineSwitch.current }
        var byArgument: @MainActor () -> Bool = { SyncEngineSwitch.launchedByArgument }
        var inMemory: @MainActor () -> Bool = { ModelContainerFactory.isRunningInMemory }
        var mirrorRunning: @MainActor () -> Bool = { ModelContainerFactory.isCloudKitEnabled }
        var signedIn: @MainActor () -> Bool = { CloudSyncMonitor.shared.accountStatus == .available }
        var caughtUp: @MainActor () -> Bool = {
            SyncEngineAutoMove.caughtUp(CloudSyncMonitor.shared.state, difference: CloudSyncMonitor.shared.recordDifference)
        }
        /// The mirror has ended an import in this launch (`CloudSyncMonitor.importEndedThisLaunch`).
        var mirrorTried: @MainActor () -> Bool = { CloudSyncMonitor.shared.importEndedThisLaunch }
        /// What a move now would leave in the earlier sync's zone (for the log, when patience ran out); nil when no
        /// comparison of iCloud's records was believed in this launch, so nobody knows.
        var leftBehind: @MainActor () -> Int? = {
            CloudSyncMonitor.shared.recordDifference.map { SyncEngineAutoMove.leftBehind($0) }
        }
        var now: @MainActor () -> Date = { Date() }
        var log: @MainActor (String) -> Void = { CloudSyncMonitor.shared.write(.note, $0) }
        /// The hand move's steps, without a relaunch.
        var move: @MainActor () async throws -> Void
    }

    /// Runs the rules for this launch: the look, George's word where it is needed, then a decision each time the
    /// mirror's state changes or the app comes forward.
    @MainActor
    @Observable
    final class Runner {
        /// This launch's runner, while the move is on (nil when off: nothing was made).
        static private(set) var shared: Runner?

        /// The line a person sees (R4), or nil.
        private(set) var line: String?
        /// George's word as this launch knows it.
        private(set) var word: Word = .notAsked

        @ObservationIgnored let storeName: String
        @ObservationIgnored let defaults: UserDefaults
        @ObservationIgnored private let live: Live
        @ObservationIgnored private let look: SyncEngineZoneLooking
        @ObservationIgnored private let asker: SyncEngineWordAsking
        @ObservationIgnored private(set) var zone: ZoneLook = .notYet
        @ObservationIgnored private(set) var looks = 0
        @ObservationIgnored private(set) var asks = 0
        @ObservationIgnored private(set) var tried = false
        /// Why this launch's try failed, or nil (brief 201, round 2b: a key outlived the launch, and later launches said
        /// "tries again the next time it opens" where they would not try, or before they tried). The sync log keeps
        /// every failure (`failureKey` and its line).
        @ObservationIgnored private(set) var failedThisLaunch: FailedTry?
        @ObservationIgnored private var lastLooked: Date?
        @ObservationIgnored private var lastAsked: Date?
        @ObservationIgnored private var isLooking = false
        @ObservationIgnored private var isAsking = false
        @ObservationIgnored private var countedThisLaunch = false
        @ObservationIgnored private var watching = false
        /// The Mac's own activation, heard (`listenForActivation`).
        @ObservationIgnored private var activation: NSObjectProtocol?
        /// Whether the launch was signed in when it last decided: what a look found belongs to that account.
        @ObservationIgnored private var wasSignedIn: Bool?
        /// The move, the look and the question in flight (the tests wait for them).
        @ObservationIgnored private(set) var moving: Task<Void, Never>?
        @ObservationIgnored private(set) var looking: Task<Void, Never>?
        @ObservationIgnored private(set) var asking: Task<Void, Never>?

        init(storeName: String, defaults: UserDefaults, live: Live, look: SyncEngineZoneLooking, asker: SyncEngineWordAsking) {
            self.storeName = storeName
            self.defaults = defaults
            self.live = live
            self.look = look
            self.asker = asker
        }

        /// From `HITListApp.init`, after the engine's own launch. With the move off: returns at once and makes
        /// nothing (no look, no question, no observer, no key read or written).
        @discardableResult
        static func start(container: ModelContainer, isOn: Bool = SyncEngineAutoMove.isOn()) -> Runner? {
            guard isOn else { return nil }
            let storeName = ModelContainerFactory.storeName
            let zone = SyncEngineSwitch.zoneName(storeName: storeName, isDebug: SyncEngineSwitch.isDebugBuild,
                                                 arguments: ProcessInfo.processInfo.arguments)
            var live = Live(move: {
                try await SyncEngine.move(to: .own, container: container, relaunch: false)
            })
            #if DEBUG
            if storeName != ModelContainerFactory.mainStoreName {
                // A rehearsal reads the move's lines from the app's standard output, on a phone as on a Mac.
                live.log = { line in
                    CloudSyncMonitor.shared.write(.note, line)
                    print("REHEARSAL automove: \(line)")
                    fflush(stdout)
                }
            }
            #endif
            let runner = Runner(storeName: storeName, defaults: AppGroup.defaults, live: live,
                                look: CloudKitZoneLook(containerID: SyncEngineSwitch.containerID, zoneName: zone),
                                asker: CloudKitWord())
            shared = runner
            runner.begin()
            runner.listenForActivation()
            return runner
        }

        /// The Mac: a person coming back to the app is its own activation (round 39, brief 201: runbook F3). A Mac app
        /// left for another keeps its scene "active" (round 35, as `StreamInbox` and `CloudSyncMonitor` found), so
        /// SwiftUI's scene hook never told the runner, and a Mac left open for days asked again only when the mirror's
        /// marks changed. Each activation is a `cameForward`, under the same half-hour floor (`shouldAsk`,
        /// `shouldLook`). The iPhone and iPad come forward through the scene hook, as before: nothing here.
        func listenForActivation(center: NotificationCenter = .default) {
            #if os(macOS)
            guard activation == nil else { return }
            activation = center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cameForward() }
            }
            #endif
        }

        /// The first decision (which starts the look where the rules want it), and the watch on the mirror's state.
        func begin() {
            evaluate()
            watchMirror()
        }

        func facts() -> Facts {
            let preferred = SyncEngineSwitch.nextEngine(storeName: storeName, defaults: defaults)
            let clock = live.now()
            let waited = SyncEngineAutoMove.waitedLongEnough(
                readySince: defaults.object(forKey: SyncEngineAutoMove.readySinceKey(storeName)) as? Date,
                launches: defaults.integer(forKey: SyncEngineAutoMove.readyLaunchesKey(storeName)), now: clock)
            // A yes is stale while it is being asked again: `lastAsked` is then the new question's start and `word` still
            // the old yes, so any decision before the answer lands would read it as fresh and move (brief 201's second
            // review, finding 1). Otherwise it is as old as the question that brought it (`lastAsked`, set when that ask
            // began), and stale from half an hour on or when the clock reads earlier (`isStale(age:)`).
            let stale = word == .go
                && (isAsking || (lastAsked.map { SyncEngineAutoMove.isStale(age: clock.timeIntervalSince($0)) } ?? true))
            return Facts(isOn: true, engine: live.engine(), preferred: preferred, byArgument: live.byArgument(),
                         inMemory: live.inMemory(), mirrorRunning: live.mirrorRunning(), signedIn: live.signedIn(),
                         caughtUp: live.caughtUp(), waitedLongEnough: waited, mirrorTriedThisLaunch: live.mirrorTried(),
                         word: word, wordIsStale: stale,
                         resetWaiting: ModelContainerFactory.requestedReset(in: defaults) == storeName,
                         movedBefore: SyncEngineAutoMove.movedBefore(store: storeName, defaults: defaults),
                         triedThisLaunch: tried, zone: zone)
        }

        /// Decides once more, and acts. Returns what was decided (the tests read it).
        @discardableResult
        func evaluate() -> Decision {
            forgetAnotherAccountsAnswers()
            let now = facts()
            let clock = live.now()
            if !isLooking, SyncEngineAutoMove.shouldLook(now, sinceLastLook: lastLooked.map { clock.timeIntervalSince($0) }) {
                lookForZone()
            }
            if !isAsking, SyncEngineAutoMove.shouldAsk(now, sinceLastAsk: lastAsked.map { clock.timeIntervalSince($0) }) {
                askForWord()
            }
            let decision = SyncEngineAutoMove.decide(now)
            switch decision {
            case .move:
                tried = true
                if !now.caughtUp { live.log(SyncEngineAutoMove.patienceLine(leftBehind: live.leftBehind())) }
                moving = Task { await self.move() }
            case .wait(.mirrorBehind):
                // Counted once the mirror has had its chance in this launch: every launch is behind at its start, and
                // one made in the background for a push would otherwise count as a launch the mirror failed in.
                if now.mirrorTriedThisLaunch { countReadyLaunch() }
            default:
                break
            }
            refreshLine()
            return decision
        }

        /// The account went away and came back in one launch (a sign-out and a sign-in while a Mac stayed open): the
        /// zone that was found, and the word, were the earlier account's. Both are asked again.
        private func forgetAnotherAccountsAnswers() {
            let signedIn = live.signedIn()
            defer { wasSignedIn = signedIn }
            guard let wasSignedIn, wasSignedIn != signedIn else { return }
            zone = .notYet
            word = .notAsked
            lastLooked = nil
            lastAsked = nil
        }

        /// The app came forward: a "not yet" may have become a yes, or another device may have moved.
        func cameForward() {
            guard !tried else { return }
            evaluate()
        }

        /// The move, once: the hand move's steps, then the store remembers it was moved by itself.
        func move() async {
            tried = true
            guard !SyncEngineAutoMove.movedBefore(store: storeName, defaults: defaults) else { return }
            do {
                try await live.move()
                defaults.set(Date(), forKey: SyncEngineAutoMove.movedAtKey(storeName))
                defaults.removeObject(forKey: SyncEngineAutoMove.failureKey(storeName))
                defaults.removeObject(forKey: SyncEngineAutoMove.readySinceKey(storeName))
                defaults.removeObject(forKey: SyncEngineAutoMove.readyLaunchesKey(storeName))
                live.log("Moved to the new sync by itself, after a backup; finishes at the next launch")
                SyncEngineMoveFinish.moveWritten()
            } catch {
                let words = SyncEngineWords.error(error)
                defaults.set("\(ISO8601DateFormatter().string(from: Date())) \(words)", forKey: SyncEngineAutoMove.failureKey(storeName))
                failedThisLaunch = error is SyncEngine.KeptCopyNotWritten ? .copy
                    : SyncEngineAutoMove.isDiskFull(error) ? .diskFull : .backup
                live.log("The move to the new sync didn't happen: \(SyncEngineAutoMove.sentence(words)) HITList tries again at its next launch")
                // The line follows the earlier sync's state from here on (`failedShown`): the watch stays while it is said.
                watchMirror()
            }
            refreshLine()
        }

        /// R1's patience is counted from the first launch that was ready but for the mirror, once per launch.
        private func countReadyLaunch() {
            guard !countedThisLaunch else { return }
            countedThisLaunch = true
            if defaults.object(forKey: SyncEngineAutoMove.readySinceKey(storeName)) == nil {
                defaults.set(live.now(), forKey: SyncEngineAutoMove.readySinceKey(storeName))
            }
            defaults.set(defaults.integer(forKey: SyncEngineAutoMove.readyLaunchesKey(storeName)) + 1,
                         forKey: SyncEngineAutoMove.readyLaunchesKey(storeName))
        }

        private func lookForZone() {
            looks += 1
            isLooking = true
            lastLooked = live.now()
            let look = self.look
            looking = Task {
                let result: ZoneLook
                do { result = try await look.zoneExists() ? .found : .absent } catch { result = .unknown }
                self.zoneLooked(result)
            }
        }

        func zoneLooked(_ result: ZoneLook) {
            isLooking = false
            if result != zone {
                live.log("Looked for the new sync's zone: \(result == .found ? "found, another device has moved" : result == .absent ? "not there" : "couldn't tell")")
            }
            zone = result
            evaluate()
        }

        private func askForWord() {
            asks += 1
            isAsking = true
            lastAsked = live.now()
            let asker = self.asker
            asking = Task {
                let answer = await asker.ask()
                self.wordAnswered(answer)
            }
        }

        func wordAnswered(_ answer: Word) {
            isAsking = false
            word = answer
            evaluate()
        }

        /// The waiting move was taken back (`SyncEngineMoveFinish.checkAccount`): the line no longer says it moves.
        func moveTakenBack() { refreshLine() }

        private func refreshLine() {
            let moved = SyncEngineSwitch.nextEngine(storeName: storeName, defaults: defaults) == .own
                && live.engine() == .mirror
            line = SyncEngineAutoMove.line(zone: zone, moved: moved, failed: failedShown())
        }

        /// This launch's failed try, while it is what the person needs to read (brief 201, rounds 2 and 2b), or nil:
        /// - only where the app may still move this store by itself: on the earlier sync, and never moved by itself
        ///   nor kept there by its person since (a later move by hand, a Cancel, a move back);
        /// - on a device waiting to join (the account's zone found), whenever that holds: its line says why it waits;
        /// - on the first device of an account, only while the rules would move it now (as if it had not tried: the
        ///   word go and not since paused, signed in) with the earlier sync caught up. Signed out, paused for a full
        ///   iCloud, offline or behind, the earlier sync's own words come first, as before brief 201. A yes old
        ///   enough to be asked again before a move still counts here: asking again is for a move, not for words.
        private func failedShown() -> FailedTry? {
            guard let failed = failedThisLaunch, live.engine() == .mirror,
                  !SyncEngineAutoMove.movedBefore(store: storeName, defaults: defaults) else { return nil }
            if zone == .found { return failed }
            var now = facts()
            now.triedThisLaunch = false
            now.wordIsStale = false
            return SyncEngineAutoMove.decide(now) == .move && now.caughtUp ? failed : nil
        }

        /// Each change of the mirror's marks asks again (no timer).
        private func watchMirror() {
            guard !watching else { return }
            watching = true
            withObservationTracking {
                _ = CloudSyncMonitor.shared.state
                _ = CloudSyncMonitor.shared.accountStatus
                _ = CloudSyncMonitor.shared.recordDifference
            } onChange: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.watching = false
                    guard !self.tried else {
                        // Tried: nothing more to decide this launch, only the line while it says the try failed.
                        guard self.failedThisLaunch != nil else { return }
                        self.refreshLine()
                        self.watchMirror()
                        return
                    }
                    self.evaluate()
                    self.watchMirror()
                }
            }
        }
    }
}
