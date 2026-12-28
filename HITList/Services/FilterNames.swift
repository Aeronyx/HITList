import Foundation
import SwiftData
import HITListCore

/// Saved filters follow a Group or label that gets another name (round 42). Until 1.0.1 a filter went on asking for the old one and found
/// nothing, and nobody said so.
enum FilterNames {
    /// After the rename. Every saved filter that has the old name in it has the new one, and is returned; saving is the caller's. Nothing
    /// changes while another of the kind still has the old name: the filters may mean that one.
    @MainActor
    @discardableResult
    static func follow(_ what: FilterQuery.Named, from old: String, to new: String, in context: ModelContext) -> [SavedFilter] {
        guard old != new, let filters = try? context.fetch(FetchDescriptor<SavedFilter>()) else { return [] }
        let names: [String] = switch what {
        case .group: ((try? context.fetch(FetchDescriptor<Project>())) ?? []).map(\.name)
        case .label: ((try? context.fetch(FetchDescriptor<TaskLabel>())) ?? []).map(\.name)
        }
        let isOnlyACase = old.caseInsensitiveCompare(new) == .orderedSame
        guard isOnlyACase || !names.contains(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) else { return [] }
        return filters.filter { filter in
            let query = FilterQuery.renaming(what, old, to: new, in: filter.query)
            guard query != filter.query else { return false }
            filter.query = query
            filter.touch()
            return true
        }
    }
}
