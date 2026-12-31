import Foundation

/// Dragging a Group to a new place in the Mac sidebar or in Browse (brief 57): every Group gets its place
/// in the new order as its `sortOrder` (0, 1, 2…), which also repairs duplicates left by Groups made on two
/// devices before they synced. Only Groups whose place changed are written to, so only they sync, and only the dragged one is dated:
/// one that another device had deleted meanwhile came back when a Group was dragged past it (`TaskActions.place`).
@MainActor
enum GroupReorder {
    static func move(_ projects: [Project], from source: IndexSet, to destination: Int) {
        let dragged = Set(source.map { projects[$0].persistentModelID })
        var reordered = projects
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, project) in reordered.enumerated() where project.sortOrder != index {
            project.sortOrder = index
            if dragged.contains(project.persistentModelID) { project.touch() }
        }
        try? reordered.first?.modelContext?.save()
    }

    /// The same for the saved filters, in the sidebar.
    static func move(_ filters: [SavedFilter], from source: IndexSet, to destination: Int) {
        let dragged = Set(source.map { filters[$0].persistentModelID })
        var reordered = filters
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, filter) in reordered.enumerated() where filter.sortOrder != index {
            filter.sortOrder = index
            if dragged.contains(filter.persistentModelID) { filter.touch() }
        }
        try? reordered.first?.modelContext?.save()
    }
}
