import Foundation
import HITListCore

/// What Claude deleted on this device within 30 days (brief 222), so that restore_tasks can bring it back whole. A file for
/// each store in the app's own Application Support: never the App Group, which other processes read, and never iCloud, whose
/// devices take the deletion as meant.
///
/// A copy is written before the task goes; a delete that can't be written down first is not made.
struct ClaudeDeletedTasks {
    /// One task that was named in a delete, with the sub-tasks that went with it.
    struct Entry: Codable, Equatable {
        var deletedAt: Date
        /// The iCloud account it was deleted under, as this device keeps it (`AccountWatch`: a one-way key). Another person's
        /// store on the same device gives nothing of it back.
        var account: String?
        /// The task first, then its sub-tasks, as a backup holds them.
        var tasks: [Snapshot.TaskRecord]
        /// Their labels by name, for the rule: who may see what was deleted is asked again when it is to come back.
        var labels: [UUID: [String]]
        /// The labels of the task a sub-task was under, which it was seen by.
        var labelsAbove: [String]?
        /// The names of its Group and its Switchboard: one of the name takes it back when the very one is gone.
        var group: String?
        var board: String?

        var id: UUID? { tasks.first?.id }
    }

    let url: URL
    var account: String?

    static let keeps: TimeInterval = TimeInterval(ClaudeTools.keptDays) * 86_400

    /// The one of the store this launch opened. A process that hosts tests has the real app's Application Support on a Mac, so
    /// it is given a folder of its own (`ModelContainerFactory.hostsTests`).
    static var live: ClaudeDeletedTasks {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        let folder = ModelContainerFactory.hostsTests ? FileManager.default.temporaryDirectory : URL.applicationSupportDirectory
        return ClaudeDeletedTasks(url: folder.appending(path: "Deleted by Claude (\(name)).json"), account: AccountWatch(defaults: AppGroup.defaults).lastAccount)
    }

    /// Everything the file has that is not too old, whoever deleted it. One that can't be read (a later build's) is set aside
    /// under another name, not written over: what it holds stays on the device.
    private func all(now: Date) throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            try FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("unreadable \(Int(now.timeIntervalSince1970)).json"))
            return []
        }
        return entries.filter { now.timeIntervalSince($0.deletedAt) < Self.keeps }
    }

    /// This account's, the last deleted first.
    func entries(now: Date) throws -> [Entry] {
        try all(now: now).filter { $0.account == account }.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// Takes these down; what is too old goes. One deleted before is held as it is now.
    func add(_ entries: [Entry], now: Date) throws {
        let ids = Set(entries.compactMap(\.id))
        try write(all(now: now).filter { entry in entry.id.map { !ids.contains($0) } ?? false } + entries)
    }

    /// Forgets the ones with these ids: back in the store, or never gone.
    func remove(_ ids: Set<UUID>, now: Date) throws {
        try write(all(now: now).filter { entry in entry.id.map { !ids.contains($0) } ?? false })
    }

    private func write(_ entries: [Entry]) throws {
        guard !entries.isEmpty else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}
