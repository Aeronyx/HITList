import SwiftUI
import HITListCore

/// A list's rows, yours and the shared ones among them.
struct ListRowsForEach<Own: View, Shared: View>: View {
    let rows: [TaskListRow]
    @ViewBuilder let own: (TaskItem) -> Own
    @ViewBuilder let shared: (SharedRow) -> Shared

    var body: some View {
        if let tasks = Self.ownTasks(rows) {
            ForEach(tasks) { own($0) }
        } else {
            ForEach(rows) { row in
                switch row.kind {
                case .own(let task): own(task)
                case .shared(let task): shared(task)
                }
            }
        }
    }

    /// The rows as tasks when none of them is a shared one.
    static func ownTasks(_ rows: [TaskListRow]) -> [TaskItem]? {
        var tasks: [TaskItem] = []
        tasks.reserveCapacity(rows.count)
        for row in rows {
            guard let task = row.ownTask else { return nil }
            tasks.append(task)
        }
        return tasks
    }
}
