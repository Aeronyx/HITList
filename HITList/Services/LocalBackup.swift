import Foundation
import SwiftData
import OSLog
import HITListCore

/// A daily JSON snapshot (the Export JSON format) in the app's Documents folder, newest 14 kept.
/// iOS shows the folder in Files (On My iPhone → HITList); macOS keeps it in the app's sandbox
/// container, reachable through Settings → Show backups in Finder. Restore is Import JSON.
enum LocalBackup {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    static let lastBackupKey = "backup.lastLocalAt"
    static let keep = 14
    static let interval: TimeInterval = 24 * 3600

    static var directory: URL { URL.documentsDirectory }

    /// Due when there is no earlier backup, the last one is 24 h old, or the clock went backwards.
    static func isDue(lastBackup: Date?, now: Date) -> Bool {
        guard let lastBackup else { return true }
        return now.timeIntervalSince(lastBackup) >= interval || lastBackup > now
    }

    /// `HITList-2026-10-28.json`, in the local calendar day. The names sort chronologically.
    static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return "HITList-\(formatter.string(from: date)).json"
    }

    /// The backups in `directory`, oldest first. Other files are ignored.
    static func backups(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0.wholeMatch(of: #/HITList-\d{4}-\d{2}-\d{2}\.json/#) != nil }
            .sorted()
            .map { directory.appending(path: $0) }
    }

    /// Writes `data` as today's backup (replacing an earlier one from the same day), then deletes all
    /// but the newest `keep` (`rotate`: never the file just written).
    @discardableResult
    static func write(_ data: Data, in directory: URL, now: Date, keep: Int = keep) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: fileName(for: now))
        try data.write(to: url, options: .atomic)
        return try rotate(directory, keeping: url, now: now, keep: keep)
    }

    /// Deletes all but the newest `keep` backups in `directory`, and never `written`, which it returns once it is sure
    /// the file is there. Newest by name (the day), except that a name dated more than a day after `now` counts as the
    /// oldest, so such files go first (brief 198, round 1, review finding 2): a clock that ran ahead for a fortnight and
    /// was then put right left fourteen of them, and each real day's file, the oldest name, was the one removed. Brief
    /// 198 (roundtrip review finding 10): with the device's clock set to an earlier day, the file just written has the
    /// oldest name, and rotation deleted it and returned it as written, success recorded; the move to the new sync then
    /// made no kept copy and moved a store with no backup.
    private static func rotate(_ directory: URL, keeping written: URL, now: Date, keep: Int) throws -> URL {
        let fm = FileManager.default
        // A name after tomorrow's is from a clock that ran ahead (tomorrow's itself may be a trip east): oldest of all.
        let tomorrow = fileName(for: now.addingTimeInterval(86_400))
        let all = backups(in: directory)
        let ordered = all.filter { $0.lastPathComponent > tomorrow } + all.filter { $0.lastPathComponent <= tomorrow }
        for old in ordered.dropLast(keep) where old.lastPathComponent != written.lastPathComponent {
            try? fm.removeItem(at: old)
        }
        guard fm.fileExists(atPath: written.path) else { throw BackupError.notThere(written.lastPathComponent) }
        return written
    }

    /// `HITList before the new sync 2026-11-20.json`, beside the daily backups and never rotated away (the name does
    /// not match theirs): the copy made as a store moves to HITList's own sync (round 34). Import JSON reads it.
    static func beforeTheNewSyncName(for backup: URL) -> String {
        let day = backup.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "HITList-", with: "")
        return "HITList before the new sync \(day).json"
    }

    /// The copies kept before the new sync in `directory`, oldest first.
    static func keptBeforeTheNewSync(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0.wholeMatch(of: #/HITList before the new sync \d{4}-\d{2}-\d{2}\.json/#) != nil }
            .sorted()
            .map { directory.appending(path: $0) }
    }

    /// Copies `backup` to its kept name in the same folder. **One of the same day stays as it is**: a store moved,
    /// moved back and moved again in one day would otherwise keep, under "before the new sync", a copy made after
    /// the new sync had already had the store (brief 172). A failure is logged and returns nil; the backup itself was
    /// written. The move to the new sync is the exception: it stops when this copy cannot be kept (brief 201).
    @discardableResult
    static func keepBeforeTheNewSync(_ backup: URL) -> URL? {
        let kept = backup.deletingLastPathComponent().appending(path: beforeTheNewSyncName(for: backup))
        do {
            if FileManager.default.fileExists(atPath: kept.path) { return kept }
            try FileManager.default.copyItem(at: backup, to: kept)
            return kept
        } catch {
            log.error("backup: the copy kept before the new sync was not written: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The words of the last backup that failed, until one succeeds (Settings → Backups says them).
    static let lastFailureKey = "backup.lastFailure"

    /// A backup's path for a log: from `/Library/` on, never the home folder (it holds the Mac user's short name); where
    /// there is no `/Library/` (the iPhone's Documents), the folder and the file.
    static func shownPath(_ url: URL) -> String {
        let path = url.path
        if let range = path.range(of: "/Library/") { return String(path[range.lowerBound...]) }
        return url.pathComponents.suffix(2).joined(separator: "/")
    }

    /// The sync log, where a failed daily backup is an error line.
    @MainActor
    static let syncLog: ProfileStore.Log = { CloudSyncMonitor.shared.write(.note, $0, level: $1, fields: $2) }

    /// The sync log's words when a daily backup finished after an account change and was not kept (brief 198).
    static let discardedAfterAccountChange = "The daily backup begun before the iCloud account changed was not kept, since it may hold the previous account's tasks: this account's first backup is made the next time HITList comes to the front"

    /// The sync log's line when the day's backup is in the backups folder (brief 198, round 1): its count, no path.
    static func writtenLine(tasks: Int) -> String { "Daily backup written (\(tasks) tasks)" }

    /// The daily backup in flight, so two activations close together make one.
    @MainActor private static var dailyInFlight: Task<Void, Never>?
    /// Whether a daily backup is in flight (the race tests' tear-down asks, brief 198 round 1).
    @MainActor static var isDailyInFlight: Bool { dailyInFlight != nil }

    /// How many times this process has set the backups aside for an iCloud account change (`setAside`; brief 198). The
    /// daily backup notes it as it begins and puts its file in the backups folder only if it is unchanged when the file
    /// is ready: both on the main actor, so no set-aside can come between that check and the file's arrival. It covers
    /// a backup in flight when the account changes, not one begun after the set-aside while the store is still being
    /// emptied (round 1, review finding 1; for brief 210).
    @MainActor private(set) static var accountChanges = 0

    /// Called on scene activation: backs up when the last backup is at least 24 h old. The snapshot is built, encoded and
    /// written off the main thread, on a context of its own (round 32, review 152 finding 5); the returned task ends
    /// when it is written. A failure goes to the sync log as an error and stays in `lastFailureKey` until a backup
    /// succeeds (151 C14). `write` writes the file (tests replace it).
    /// `ownsBackups`: this launch owns the device's backups (`ModelContainerFactory.ownsDeviceState`: the real store's
    /// own launch, never a process that hosts tests). A Debug build on the Mac opens HITList-Development.store but
    /// shares this folder and `lastBackupKey` with the TestFlight app, so it backs nothing up: its data would replace
    /// the day's real backup, and marking the day done would leave the real data unsaved for 24 hours.
    ///
    /// Brief 198 (review 2): `write` writes into a folder of its own in `staging` (the app's tmp; tests pass their own),
    /// out of `directory`, and one left there by a kill is removed as a later day's backup starts (`removeLeftStaging`);
    /// the file is moved into `directory` (`place`, which replaces the day's earlier file and keeps the newest `keep`, as
    /// `write` does) on the main actor. If the account changed while it was in flight (`accountChanges`), it may hold the previous account's
    /// tasks: it is not kept, nothing is marked done, and the sync log says so (`discardedAfterAccountChange`). It used to
    /// be written straight into `directory`, where a backup in flight when the account changed arrived after the
    /// previous account's backups had left, among the next account's (replacing one of the same day and pushing the
    /// oldest out of the newest 14), and marked that account's day as backed up. Not covered: a backup begun after the
    /// set-aside, in the seconds while the store is still being emptied of the previous account's tasks (round 1,
    /// review finding 1, as in 0.9.21; brief 210 waits for the store to settle first).
    @MainActor
    @discardableResult
    static func runIfDue(context: ModelContext, defaults: UserDefaults = AppGroup.defaults,
                         directory: URL = directory, now: Date = .now, ownsBackups: Bool = ModelContainerFactory.ownsDeviceState,
                         syncLog: @escaping ProfileStore.Log = LocalBackup.syncLog,
                         staging stagingRoot: URL = FileManager.default.temporaryDirectory,
                         write: @escaping (Data, URL, Date) throws -> URL = { try LocalBackup.write($0, in: $1, now: $2) }) -> Task<Void, Never>? {
        guard ownsBackups else {
            log.info("Local backup skipped: this run uses \(ModelContainerFactory.openedStoreDescription, privacy: .public); backups are HITList.store's")
            return nil
        }
        guard dailyInFlight == nil, isDue(lastBackup: defaults.object(forKey: lastBackupKey) as? Date, now: now) else { return nil }
        let container = context.container
        let device = SnapshotBuilder.deviceName()
        let account = accountChanges
        let staging = stagingRoot.appending(path: "\(stagingPrefix)\(UUID().uuidString)", directoryHint: .isDirectory)
        let work = Task.detached(priority: .utility) { () -> Result<(URL, Int)?, Error> in
            // Round 2: the sweep rides with the day's write, off the main thread, before this backup's own folder exists.
            removeLeftStaging(in: stagingRoot)
            return Result { try backUp(ModelContext(container), deviceName: device, directory: staging, now: now, write: write) }
        }
        let task = Task { @MainActor in
            defer {
                dailyInFlight = nil
                try? FileManager.default.removeItem(at: staging)
            }
            switch await work.value {
            case .success(let written?):
                guard accountChanges == account else {
                    syncLog(discardedAfterAccountChange, .error, ["file": written.0.lastPathComponent])
                    break
                }
                do {
                    recordSuccess(url: try place(written.0, in: directory, now: now), tasks: written.1, now: now, defaults: defaults)
                    // Round 1 (review finding 7): once a day, in the person's sync log, with no path.
                    syncLog(writtenLine(tasks: written.1), .notice, [:])
                } catch {
                    recordFailure(error, defaults: defaults, syncLog: syncLog)
                }
            case .success(nil):
                break
            case .failure(let error):
                recordFailure(error, defaults: defaults, syncLog: syncLog)
            }
        }
        dailyInFlight = task
        return task
    }

    /// The start of the name of the daily backup's own folder in tmp (`runIfDue`).
    static let stagingPrefix = "HITList daily backup "
    /// How old such a folder must be before `removeLeftStaging` takes it away.
    static let stagingLeftAfter: TimeInterval = 3600

    /// Brief 198, round 1 (review finding 4b): a kill between the write and the move (iOS ending a suspended app, ⌘Q, a
    /// crash) skips the daily backup's `defer` and leaves its own folder in tmp, a whole copy of the person's tasks, for
    /// good and across an account change. When the next day's backup starts (a launch that owns the backups, no daily
    /// backup in flight, the day due), every such folder older than `stagingLeftAfter` (by the later of its creation
    /// and modification dates; one with no date stays) is removed, on the backup's own thread before it writes: an
    /// orphan goes within a day, not at the next activation. Its cost, one listing of tmp, is paid once a day off the
    /// main thread (round 2: a review measured about 100 ms for two thousand entries, and a Mac's container tmp is
    /// also where every hosted test leaves its files). Finding 4a stays as it is: iOS may empty tmp while the app is
    /// suspended between the write and the move; the move then fails, Settings and the sync log say so, and the next
    /// activation writes the backup again.
    @discardableResult
    nonisolated static func removeLeftStaging(in root: URL, now: Date = Date()) -> Int {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        var removed = 0
        for entry in entries where entry.lastPathComponent.hasPrefix(stagingPrefix) {
            let values = try? entry.resourceValues(forKeys: keys)
            guard let made = [values?.creationDate, values?.contentModificationDate].compactMap({ $0 }).max(),
                  now.timeIntervalSince(made) > stagingLeftAfter else { continue }
            if (try? fm.removeItem(at: entry)) != nil { removed += 1 }
        }
        if removed > 0 { log.notice("\(leftStagingLine(removed: removed, root: root), privacy: .public)") }
        return removed
    }

    /// The sweep's line, naming a test's own folder as such (round 2): any root but the system's temporary folder.
    nonisolated static func leftStagingLine(removed: Int, root: URL) -> String {
        let tag = root.standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL ? "" : " (a test's folder)"
        return "Local backup\(tag): \(removed) folder(s) left in tmp by an interrupted daily backup removed"
    }

    /// Moves the daily backup written in its own folder into `directory` under its own name, replacing one of the same
    /// day, then deletes all but the newest `keep`: what `write` does in place (brief 198). On the main actor, where
    /// `setAside` runs, so an account change comes before it or after it, never during.
    @MainActor
    private static func place(_ written: URL, in directory: URL, now: Date, keep: Int = keep) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appending(path: written.lastPathComponent)
        if fm.fileExists(atPath: target.path) {
            _ = try fm.replaceItemAt(target, withItemAt: written)
        } else {
            try fm.moveItem(at: written, to: target)
        }
        return try rotate(directory, keeping: target, now: now, keep: keep)
    }

    /// Builds, encodes and writes a backup of what `context` holds; nil when there is nothing to back up. Runs on any
    /// thread with a context of its own.
    nonisolated private static func backUp(_ context: ModelContext, deviceName: String, directory: URL, now: Date,
                                           write: (Data, URL, Date) throws -> URL) throws -> (URL, Int)? {
        let snapshot = try SnapshotBuilder.build(from: context, deviceName: deviceName)
        guard !(snapshot.tasks.isEmpty && snapshot.projects.isEmpty && snapshot.labels.isEmpty) else { return nil }
        return (try write(try snapshot.jsonData(), directory, now), snapshot.tasks.count)
    }

    @MainActor
    private static func recordSuccess(url: URL, tasks: Int, now: Date, defaults: UserDefaults) {
        defaults.set(now, forKey: lastBackupKey)
        defaults.removeObject(forKey: lastFailureKey)
        log.notice("Local backup written: \(shownPath(url), privacy: .public) (\(tasks) tasks)")
    }

    @MainActor
    private static func recordFailure(_ error: Error, defaults: UserDefaults, syncLog: ProfileStore.Log) {
        let words = error.localizedDescription
        defaults.set(words, forKey: lastFailureKey)
        log.error("Local backup failed: \(words, privacy: .public)")
        syncLog("The daily backup failed: \(words)", .error, SyncLogFormat.errorFields(error))
    }

    /// Writes a backup now. Returns nil without writing when the store has no tasks, projects or labels:
    /// an empty store (just after a reset or an iCloud sign-out, before the import) is not worth a slot.
    /// Throws `BackupError.notTheRealStore` when this launch does not own the device's backups (`ownsBackups`, see `runIfDue`).
    @MainActor
    @discardableResult
    static func run(context: ModelContext, defaults: UserDefaults = AppGroup.defaults,
                    directory: URL = directory, now: Date = .now, ownsBackups: Bool = ModelContainerFactory.ownsDeviceState) throws -> URL? {
        guard ownsBackups else { throw BackupError.notTheRealStore(ModelContainerFactory.openedStoreDescription) }
        guard let written = try backUp(context, deviceName: SnapshotBuilder.deviceName(), directory: directory, now: now,
                                       write: { try write($0, in: $1, now: $2) }) else {
            log.info("Local backup skipped: nothing to back up")
            return nil
        }
        recordSuccess(url: written.0, tasks: written.1, now: now, defaults: defaults)
        return written.0
    }

    // MARK: - Account switch (brief 42)

    /// Where the backups of accounts no longer signed in wait: inside the app's own container, out of the
    /// Files app and of "Show backups in Finder", one folder per hashed account (`AccountIdentity`).
    static var setAsideRoot: URL { URL.applicationSupportDirectory.appending(path: "Backups by account", directoryHint: .isDirectory) }

    struct SetAside: Equatable {
        var movedAside = 0
        var restored = 0
        /// The previous account's files that could not be set aside (a file of the same name already waits in its
        /// folder, or the move failed): they are still in the backups folder, among the next account's, whose daily
        /// backups may replace one of the same day or rotate them out (brief 198; round 1, review finding 3).
        var leftBehind = 0
        /// The current account's set-aside files that could not come back (the same name is taken in the backups
        /// folder, or the move failed): they are still in its own folder.
        var notRestored = 0
        /// Every file that stayed where it was.
        var couldNotMove: Int { leftBehind + notRestored }
    }

    /// The folder `account`'s set-aside backups go in: the hex part of its key.
    static func setAsideFolder(for account: String, in root: URL = setAsideRoot) -> URL {
        let name = account.hasPrefix(AccountIdentity.prefix) ? String(account.dropFirst(AccountIdentity.prefix.count)) : account
        return root.appending(path: name, directoryHint: .isDirectory)
    }

    /// The iCloud account changed: moves the backups in `directory` (the previous account's data) into the
    /// previous account's own folder, and brings back the current account's, if it set any aside on this
    /// device before. Nothing is deleted: a backup that would land on a file of the same name stays where it
    /// is, and is counted (`leftBehind`, `notRestored`) and logged as an error (brief 198). Forgets the last backup
    /// date, so the new account's data is backed up once it has arrived. A daily backup in flight when this runs is
    /// not kept (`accountChanges`, `runIfDue`); one begun after it is (review finding 1, brief 210).
    @MainActor
    @discardableResult
    static func setAside(previousAccount: String, currentAccount: String, directory: URL = directory,
                         root: URL = setAsideRoot, defaults: UserDefaults = AppGroup.defaults,
                         lines: (@MainActor (_ line: String, _ isError: Bool) -> Void)? = nil) -> SetAside {
        accountChanges += 1
        let fm = FileManager.default
        var result = SetAside()
        let tag = whose(directory)
        // Where its lines go: the app's log, or a test's own (round 2: so the tag here is pinned, not only the words).
        let say: @MainActor (String, Bool) -> Void = lines ?? { line, isError in
            if isError { log.error("\(line, privacy: .public)") } else { log.notice("\(line, privacy: .public)") }
        }
        let previousFolder = setAsideFolder(for: previousAccount, in: root)
        // The daily backups, the copy kept before the new sync and the copies kept before Todoist imports (round 38):
        // all of them are the previous account's tasks.
        let leaving = backups(in: directory) + keptBeforeTheNewSync(in: directory) + TodoistImportBackup.kept(in: directory)
        if !leaving.isEmpty {
            do {
                try fm.createDirectory(at: previousFolder, withIntermediateDirectories: true)
                for file in leaving {
                    let target = previousFolder.appending(path: file.lastPathComponent)
                    guard !fm.fileExists(atPath: target.path) else {
                        say("Setting a backup aside\(tag): \(file.lastPathComponent) stays in the backups folder, since one of that name is already set aside for the previous account", true)
                        continue
                    }
                    do { try fm.moveItem(at: file, to: target); result.movedAside += 1 }
                    catch { say("Setting a backup aside\(tag) failed: \(error.localizedDescription)", true) }
                }
            } catch {
                say("Backups by account folder unavailable\(tag): \(error.localizedDescription)", true)
            }
        }
        result.leftBehind = leaving.count - result.movedAside
        let currentFolder = setAsideFolder(for: currentAccount, in: root)
        let returning = backups(in: currentFolder) + keptBeforeTheNewSync(in: currentFolder)
            + TodoistImportBackup.kept(in: currentFolder)
        if !returning.isEmpty { try? fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        for file in returning {
            let target = directory.appending(path: file.lastPathComponent)
            guard !fm.fileExists(atPath: target.path) else {
                say("Restoring a set-aside backup\(tag): \(file.lastPathComponent) stays set aside, since the backups folder already holds one of that name", true)
                continue
            }
            do { try fm.moveItem(at: file, to: target); result.restored += 1 }
            catch { say("Restoring a set-aside backup\(tag) failed: \(error.localizedDescription)", true) }
        }
        result.notRestored = returning.count - result.restored
        defaults.removeObject(forKey: lastBackupKey)
        let summary = setAsideSummary(result, whose: tag)
        say(summary.notice, false)
        if let error = summary.error { say(error, true) }
        return result
    }

    /// "" for the device's own backups folder, " (a test's folder)" for any other, so that every line a test's set-aside
    /// writes in the app's log says so and never reads as a real account change (brief 198, round 1, review finding 6).
    static func whose(_ directory: URL) -> String {
        directory.standardizedFileURL == Self.directory.standardizedFileURL ? "" : " (a test's folder)"
    }

    /// `setAside`'s lines: the notice (0.9.21's words for the device's folder), and an error when anything stayed where
    /// it was.
    static func setAsideSummary(_ result: SetAside, whose: String) -> (notice: String, error: String?) {
        let notice = "Account changed\(whose): \(result.movedAside) backup(s) set aside, \(result.restored) restored"
        guard result.couldNotMove > 0 else { return (notice, nil) }
        return (notice, "Account changed\(whose): \(result.leftBehind) of the previous account's backup(s) still in the backups folder, \(result.notRestored) of this account's still set aside; nothing was renamed, replaced or deleted now, but those in the backups folder may be replaced or rotated out by this account's backups")
    }

    enum BackupError: LocalizedError, Equatable {
        /// This launch opened another store (named), not HITList.store.
        case notTheRealStore(String)
        /// The file just written (named) was not there afterwards (brief 198).
        case notThere(String)

        var errorDescription: String? {
            switch self {
            case .notTheRealStore(let store): "this run uses \(store), and backups are kept only for HITList.store"
            case .notThere(let name): "\(name) was not in the backups folder after it was written"
            }
        }
    }
}
