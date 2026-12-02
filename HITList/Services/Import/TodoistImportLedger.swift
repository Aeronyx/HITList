import Foundation
import SwiftData
import HITListCore

/// Brief 187, rule 12: which Todoist ids this store has brought, so connecting again brings only what is new in Todoist
/// since, even where the person has renamed, moved or completed what came before. A file beside the receipt, per store,
/// in the app's own Application Support (never the App Group, never iCloud): a Debug run on a side store keeps its own.
/// Each id names the run that brought it (`Receipt.runID`), so Undo last import forgets exactly that run's ids.
struct TodoistImportLedger: Codable, Equatable {
    /// What a Todoist project or label became here, and which run said so.
    struct Place: Codable, Equatable {
        var run: UUID
        /// The Group's or label's id.
        var id: UUID
    }

    /// Todoist item id (a task or a checklist line) → the run that brought it.
    var tasks: [String: UUID] = [:]
    /// Todoist filter id → the run that brought it.
    var filters: [String: UUID] = [:]
    /// Todoist project id → its Group.
    var groups: [String: Place] = [:]
    /// Todoist label name (lowercased) → its label.
    var labels: [String: Place] = [:]

    var isEmpty: Bool { tasks.isEmpty && filters.isEmpty && groups.isEmpty && labels.isEmpty }

    nonisolated static var url: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        return URL.applicationSupportDirectory.appending(path: "Todoist ids (\(store)).json")
    }

    static func load(at url: URL = url) -> TodoistImportLedger {
        guard let data = try? Data(contentsOf: url) else { return TodoistImportLedger() }
        return (try? JSONDecoder().decode(TodoistImportLedger.self, from: data)) ?? TodoistImportLedger()
    }

    func save(at url: URL = url) throws {
        guard !isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// Forgets every id `run` remembered (Undo last import).
    mutating func forget(run: UUID) {
        tasks = tasks.filter { $0.value != run }
        filters = filters.filter { $0.value != run }
        groups = groups.filter { $0.value.run != run }
        labels = labels.filter { $0.value.run != run }
    }

    /// What the plan needs: the ids brought, and the names the Groups and labels have now (one deleted since is
    /// forgotten here, so its project or label is matched by name again).
    @MainActor
    func brought(in context: ModelContext) throws -> TodoistExisting.Brought {
        var groupNames: [String: String] = [:]
        if !groups.isEmpty {
            let byID = Dictionary(try context.fetch(FetchDescriptor<Project>()).map { ($0.id, $0.name) }) { a, _ in a }
            for (todoistID, place) in groups { if let name = byID[place.id] { groupNames[todoistID] = name } }
        }
        var labelNames: [String: String] = [:]
        if !labels.isEmpty {
            let byID = Dictionary(try context.fetch(FetchDescriptor<TaskLabel>()).map { ($0.id, $0.name) }) { a, _ in a }
            for (name, place) in labels { if let now = byID[place.id] { labelNames[name] = now } }
        }
        return TodoistExisting.Brought(taskIDs: Set(tasks.keys), filterIDs: Set(filters.keys), groups: groupNames, labels: labelNames)
    }
}
