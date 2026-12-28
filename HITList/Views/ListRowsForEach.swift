import SwiftUI
import HITListCore

/// A list's rows, yours and the shared ones among them.
///
/// Where no shared task can be among them (`mixes` false) they are given as the tasks they are, not each as a choice between two kinds of
/// row: SwiftUI counts rows of one kind without building them (`TaskRowBox`), and builds every row of a list that has a choice in each.
/// `mixes` is the list's to say, by whether there is any shared task at all, never by the rows of the moment: the two forms are two lists
/// to SwiftUI, and a section that lost its only shared row would have all its others made anew in the animation that closes the gap.
struct ListRowsForEach<Own: View, Shared: View>: View {
    let rows: [TaskListRow]
    let mixes: Bool
    @ViewBuilder let own: (TaskItem) -> Own
    @ViewBuilder let shared: (SharedRow) -> Shared

    var body: some View {
        if !mixes, let tasks = Self.ownTasks(rows) {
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

    /// The rows as tasks, in their order; nil with a shared one among them, which would be lost.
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
