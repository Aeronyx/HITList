import Foundation
import SwiftData
import OSLog

/// Brief 187, round 2 (data review A1): the backup taken before a Todoist import has a name of its own,
/// `HITList before Todoist import 2026-12-02 14-30-05.json`, beside the daily backups. The day's ordinary backup, or a
/// second import that day, never replaces it, and the daily rotation never takes it away (its name is not theirs), as
/// with the copy kept before the new sync (`LocalBackup.keepBeforeTheNewSync`). Import JSON reads it like any backup.
///
/// Brief 218: Undo last import takes the same copy before it removes anything (`TodoistImportModel.performUndo`).
///
/// At an iCloud account change `LocalBackup.setAside` moves these copies with the daily backups and the copy kept before
/// the new sync: into the previous account's folder, and back when that account returns (round 38, `kept(in:)`).
enum TodoistImportBackup {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    /// `HITList before Todoist import 2026-12-02 14-30-05.json`, in the local day and clock (a file name holds no colon).
    static func name(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "HITList before Todoist import \(formatter.string(from: date)).json"
    }

    /// The copies kept before imports in `directory`, oldest first.
    static func kept(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0.wholeMatch(of: #/HITList before Todoist import \d{4}-\d{2}-\d{2} \d{2}-\d{2}-\d{2}\.json/#) != nil }
            .sorted()
            .map { directory.appending(path: $0) }
    }

    /// Copies today's backup, just written, to its own name. One of the same second stays as it is.
    @discardableResult
    static func keep(_ backup: URL, at date: Date) throws -> URL {
        let kept = backup.deletingLastPathComponent().appending(path: name(for: date))
        if FileManager.default.fileExists(atPath: kept.path) { return kept }
        try FileManager.default.copyItem(at: backup, to: kept)
        return kept
    }

    /// The backup before an import: only where this launch owns the device's backups (the app passes
    /// `ModelContainerFactory.ownsDeviceState`: the real store, not under tests; a side store or the in-memory fallback
    /// has none to take), today's backup written in `directory` and then kept under its own name. Round 3 (data review
    /// N2): the folder, the ownership and the settings it records the backup in are the caller's, so a test runs it on
    /// a temporary folder. A throw stops the import with nothing written. Returns the named copy, or nil when none was
    /// taken (not owned, or nothing in the store yet).
    @MainActor
    @discardableResult
    static func take(context: ModelContext, directory: URL, owns: Bool, defaults: UserDefaults = AppGroup.defaults,
                     now: Date = .now) throws -> URL? {
        guard owns else {
            log.info("Todoist import: no backup on \(ModelContainerFactory.openedStoreDescription, privacy: .public)")
            return nil
        }
        guard let daily = try LocalBackup.run(context: context, defaults: defaults, directory: directory, now: now,
                                              ownsBackups: owns) else { return nil }
        let kept = try keep(daily, at: now)
        log.notice("Todoist import: backup kept as \(LocalBackup.shownPath(kept), privacy: .public)")
        return kept
    }
}
