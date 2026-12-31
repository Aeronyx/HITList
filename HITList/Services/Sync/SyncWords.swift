import Foundation
import HITListCore

/// The words every sync line speaks (the bolt's label, Settings' status line, the Account row), from the same state as
/// the bolt's look, so no words anywhere claim more than the bolt. Filled: "Synced 3 min ago", the last import or
/// export the mirror finished. Hollow before this session's first import, and until the first comparison with
/// iCloud's records is in: "Last synced 3 min ago, checking…". Records that differ: what differs, in counts
/// (`difference`). Trouble and work keep their own words (`SyncState.summary`). Pure.
enum SyncWords {
    /// The status words for `state` (`CloudSyncMonitor.state`, already held to `SyncSessionGate` and
    /// `SyncRecordCheck`). `waiting`: the session still waits for its first import or its first comparison
    /// (`CloudSyncMonitor.isChecking`); `lastSynced` is the latest import or export of any launch, for "Last synced 3
    /// min ago".
    static func status(state: SyncState, waiting: Bool, lastSynced: Date?, now: Date) -> String {
        guard waiting, case .syncing = state else { return state.summary(now: now) }
        return lastSynced.map { "Last synced \(SyncState.relative($0, now: now)), checking…" } ?? "Checking with iCloud…"
    }

    /// What a believed difference says, in the audit's own words (`SyncAuditWords.title`), the ways this device can
    /// mend first: "1 label and 2 filters on this device aren't in iCloud"; two ways at most, then "and more".
    static func difference(_ difference: SyncRecordCheck.Difference) -> String {
        let order: [SyncComparison.Difference.Kind] = [.onlyHere, .newerHere, .onlyThere, .newerThere]
        let parts = order.compactMap { kind -> String? in
            let counts = difference.counts(kind)
            guard !counts.isEmpty else { return nil }
            let what = SyncAuditWords.counted(counts)
            let one = counts.values.reduce(0, +) == 1
            switch kind {
            case .onlyHere: return "\(what) on this device \(one ? "isn't" : "aren't") in iCloud"
            case .newerHere: return "\(what) changed here \(one ? "hasn't" : "haven't") reached iCloud"
            case .onlyThere: return "\(what) in iCloud \(one ? "isn't" : "aren't") on this device"
            case .newerThere: return "\(what) changed in iCloud \(one ? "hasn't" : "haven't") arrived here"
            }
        }
        guard let first = parts.first else { return "This device and iCloud differ" }
        if parts.count == 1 { return first }
        return "\(first); \(parts[1])" + (parts.count > 2 ? ", and more" : "")
    }

    /// Under the status line in Settings while records differ: where it is settled.
    static let differenceNote = "Check iCloud… below names them, and can send them to iCloud or remove them from this device."
    /// The same while HITList is still waiting on the mirror (a change on its way, records just sent again).
    static let differenceWaitingNote = "HITList is waiting for iCloud to catch up; nothing to do yet."

    // MARK: HITList's own engine (round 28)

    /// Before the engine's first whole fetch has finished (or while it starts, or fetches with nothing waiting).
    static let engineChecking = "Checking with iCloud…"

    /// "3 changes waiting to go to iCloud" / "1 change waiting to go to iCloud".
    static func engineWaiting(_ count: Int) -> String {
        "\(count == 1 ? "1 change" : "\(count) changes") waiting to go to iCloud"
    }

    /// Offline, struck through as today whatever waits (the supervisor, round 28: "struck = this device cannot reach
    /// iCloud now"); the words carry the count, exact since the engine knows it.
    static func engineOffline(waiting: Int, firstFetchDone: Bool) -> String {
        if waiting > 0 {
            return "Offline: \(waiting == 1 ? "1 change goes" : "\(waiting) changes go") to iCloud when you are back online"
        }
        return firstFetchDone ? "Offline: nothing is waiting to go to iCloud"
                              : "Offline: HITList checks with iCloud when you are back online"
    }

    /// The device is online and iCloud does not answer (round 45): what waits, when something does.
    static func engineUnreachable(waiting: Int) -> String { SyncTrouble.unreachableWords + waits(waiting) }

    /// iCloud answered that it is busy, or asked HITList to wait.
    static func engineBusy(waiting: Int) -> String { "iCloud is busy" + waits(waiting) }

    private static func waits(_ count: Int) -> String {
        count == 0 ? "" : count == 1 ? ", 1 change waits" : ", \(count) changes wait"
    }

    /// "Trying again in 20 s", "Trying again now…".
    static func tryingAgain(_ retry: SyncEngineMarks.Retry, now: Date) -> String {
        guard case .at(let date) = retry else { return "Trying again now…" }
        let seconds = Int(date.timeIntervalSince(now).rounded(.up))
        if seconds <= 0 { return "Trying again now…" }
        return "Trying again in " + (seconds < 100 ? "\(seconds) s" : "\(Int((Double(seconds) / 60).rounded(.up))) min")
    }

    static let keepsTrying = "HITList keeps trying."

    /// The second line while iCloud has answered nothing for a while and the device's network runs through a VPN. George's
    /// iPhone, 2026-12-30: a VPN was up and carried nothing for half an hour, to iCloud and to everyone else. It names what
    /// is known (a VPN is on) and what helps if that is it, and claims nothing more.
    static let tunnelNote = "A VPN is on. If this lasts, turn it off and on."
    /// How long HITList must have waited for iCloud without a single answer for that (`SyncTry.unanswered`): a minute of
    /// waiting, a minute or two by the clock, and never the hours an app was suspended.
    static let tunnelNoteAfter: TimeInterval = 60

    static func tunnelNote(trouble: SyncTrouble?, unanswered: TimeInterval, hasTunnel: Bool, isOnline: Bool) -> String? {
        guard trouble?.kind == .network, isOnline, hasTunnel, unanswered >= tunnelNoteAfter else { return nil }
        return tunnelNote
    }

    /// The name of the Settings page that holds sync, as the person sees it: one page on an iPhone and an iPad, a
    /// page of its own on the Mac (round 34, brief 169: the words sent an iPhone's person to "Settings → iCloud",
    /// a page that is not there).
    #if os(macOS)
    static let settingsPage = "iCloud"
    #else
    static let settingsPage = "iCloud & data"
    #endif

    /// Items iCloud refused for good (too large, or rejected): the Settings page names them.
    static func engineRefused(_ count: Int) -> String {
        "\(count == 1 ? "1 item" : "\(count) items") couldn't go to iCloud; Settings → \(settingsPage) names \(count == 1 ? "it" : "them")"
    }

    /// A hold's words for the status line, in a person's words: what happened and, for the red ones, that nothing was
    /// lost. (`SyncHold.words` is the engine's own, for its log.) `duplicates`: how many rows share an id; `unmerged`:
    /// how many items HITList could not merge in this launch (`SyncEngine.unmerged`), nil while a merge may still come.
    static func engineHold(_ hold: SyncHold, waiting: Int, duplicates: Int = 0, unmerged: Int? = nil) -> String {
        switch hold {
        case .noAccount: return SyncState.notSignedIn.summary()
        case .zonePurged: return "HITList's data was removed from iCloud in Settings."
        case .needsUpdate: return "Update HITList to sync: iCloud holds data from a newer version."
        case .storageFull:
            if waiting == 0 { return "iCloud is full." }
            return "iCloud is full: \(waiting == 1 ? "1 change is" : "\(waiting) changes are") waiting."
        case .iCloudNotReady:
            if waiting == 0 { return "iCloud isn't ready for this version of HITList yet." }
            return "iCloud isn't ready for this version of HITList yet: \(waiting == 1 ? "1 change is" : "\(waiting) changes are") waiting."
        case .failed(let words): return "Sync stopped: \(words)"
        case .duplicates(let keys):
            // Once the engine's merge has failed again (`SyncEngine.unmerged`) the line says so, as the hold's group
            // below it does (brief 201, round 2b): "Tidying up" above "Couldn't tidy up" said opposite things.
            let count = unmerged ?? max(duplicates, keys.count)
            let items = count == 1 ? "1 item" : "\(count) items"
            return unmerged == nil ? "Tidying up \(items) saved twice on this device"
                : "Couldn't tidy up \(items) saved twice on this device"
        }
    }
}
