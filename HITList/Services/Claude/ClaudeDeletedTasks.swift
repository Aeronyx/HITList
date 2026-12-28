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
        /// The Group's name and the Switchboard's: one that was deleted meanwhile and made again is found by it, and one that is
        /// gone is named.
        var group: String?
        var board: String?

        var id: UUID? { tasks.first?.id }
    }

    /// A list that Claude deleted and that stays in the app for tasks it doesn't see, by the name Claude knew: a filter that asks for
    /// it tells Claude nothing new (`ClaudeToolHandler.visibleFilters`).
    struct StayedList: Codable, Equatable {
        var deletedAt: Date
        var account: String?
        var kind: String
        var name: String
    }

    /// What the file holds.
    private struct Contents: Codable, Equatable {
        var tasks: [Entry] = []
        var stayed: [StayedList] = []

        /// Without what is older than `keeps`.
        func young(_ now: Date) -> Contents {
            func isYoung(_ deletedAt: Date) -> Bool { now.timeIntervalSince(deletedAt) < ClaudeDeletedTasks.keeps }
            return Contents(tasks: tasks.filter { isYoung($0.deletedAt) }, stayed: stayed.filter { isYoung($0.deletedAt) })
        }
    }

    let url: URL
    var account: String?

    static let keeps: TimeInterval = TimeInterval(ClaudeTools.keptDays) * 86_400

    /// The one of the store this launch opened. A store in memory goes with its process, and a process that hosts tests has the
    /// real app's Application Support on a Mac: each of those has a file of its own in a folder the system clears.
    static var live: ClaudeDeletedTasks {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let isPassing = ModelContainerFactory.isRunningInMemory || ModelContainerFactory.hostsTests
        let folder = isPassing ? FileManager.default.temporaryDirectory : URL.applicationSupportDirectory
        let name = isPassing ? "\(store), \(thisProcess)" : store
        return ClaudeDeletedTasks(url: folder.appending(path: "Deleted by Claude (\(name)).json"),
                                  account: AccountWatch(defaults: AppGroup.defaults).lastAccount)
    }

    private static let thisProcess = UUID().uuidString

    /// Everything the file has that is not too old, whoever deleted it. One that can't be read (a later build's) is set aside
    /// under another name, not written over: what it holds stays on the device.
    private func all(now: Date) throws -> Contents {
        guard FileManager.default.fileExists(atPath: url.path) else { return Contents() }
        let data = try Data(contentsOf: url)
        guard let all = try? JSONDecoder().decode(Contents.self, from: data) else {
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable \(Int(now.timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: url, to: aside)
            return Contents()
        }
        return all.young(now)
    }

    /// This account's, the last deleted first.
    func entries(now: Date) throws -> [Entry] {
        try all(now: now).tasks.filter { $0.account == account }.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// Takes these down; what is too old goes. One deleted before is held as it is now.
    func add(_ entries: [Entry], now: Date) throws {
        var all = try without(Set(entries.compactMap(\.id)), now: now)
        all.tasks += entries
        try write(all)
    }

    /// Forgets the ones with these ids: back in the store, or never gone.
    func remove(_ ids: Set<UUID>, now: Date) throws { try write(without(ids, now: now)) }

    private func without(_ ids: Set<UUID>, now: Date) throws -> Contents {
        var all = try all(now: now)
        all.tasks.removeAll { entry in entry.id.map(ids.contains) ?? true }
        return all
    }

    /// This account's lists that stayed.
    func stayed(now: Date) -> [StayedList] { ((try? all(now: now)) ?? Contents()).stayed.filter { $0.account == account } }

    func add(stayed lists: [StayedList], now: Date) throws {
        guard !lists.isEmpty else { return }
        var all = try all(now: now)
        all.stayed.removeAll { old in lists.contains { $0.kind == old.kind && $0.name == old.name && $0.account == old.account } }
        all.stayed += lists
        try write(all)
    }

    /// Lets go of what is older than `keeps`, which else would lie there until Claude deletes something again. Once a launch.
    func clearOld(now: Date = Date()) {
        guard let data = try? Data(contentsOf: url), let all = try? JSONDecoder().decode(Contents.self, from: data) else { return }
        let young = all.young(now)
        if young != all { try? write(young) }
    }

    private func write(_ all: Contents) throws {
        guard all != Contents() else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: url, options: .atomic)
    }
}
