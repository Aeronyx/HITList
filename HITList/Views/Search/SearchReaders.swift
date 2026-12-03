import SwiftUI
import SwiftData
import HITListCore

/// Plain-text search's tasks, read from the store (brief 212, item 5): the open top-level tasks (searched in memory by
/// core's rule, as they always were), and of the completed ones only what is shown: the newest title matches and the
/// newest matches of either kind, a few each (`CompletedSearch.newest`), and their count (`CompletedSearch.count`).
/// Before, the results held every task of the store, completed ones too, and searched all of them at each keystroke.
struct TextSearchReader<Content: View>: View {
    let text: String
    let unfinishedQuery: String?
    let now: Date
    @ViewBuilder let content: (SearchResultsModel) -> Content

    @Environment(\.modelContext) private var context
    @Query private var open: [TaskItem]
    @Query private var completedInTitle: [TaskItem]
    @Query private var completedAny: [TaskItem]

    init(text: String, unfinishedQuery: String?, now: Date, @ViewBuilder content: @escaping (SearchResultsModel) -> Content) {
        self.text = text
        self.unfinishedQuery = unfinishedQuery
        self.now = now
        self.content = content
        let words = TaskOrdering.searchWords(text)
        let cap = TaskOrdering.searchCompletedShown
        _open = Query(Self.openTasks)
        _completedInTitle = Query(CompletedSearch.newest(words, titleOnly: true, limit: cap))
        _completedAny = Query(CompletedSearch.newest(words, limit: cap))
    }

    /// The open top-level tasks, with what search reads of each in the same fetch (whether a task is a switch reads its
    /// labels; a row reads its checklist).
    static var openTasks: FetchDescriptor<TaskItem> {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted && $0.parent == nil },
                                                   sortBy: [SortDescriptor(\.createdAt)])
        descriptor.relationshipKeyPathsForPrefetching = [\.labels, \.subtasks]
        return descriptor
    }

    var body: some View {
        let words = TaskOrdering.searchWords(text)
        content(SearchResultsModel(text: text, unfinishedQuery: unfinishedQuery, open: open,
                                   completed: CompletedSearch.shown(inTitle: completedInTitle, any: completedAny, words: words),
                                   completedCount: CompletedSearch.count(words, in: context), now: now))
    }
}

/// A filter query's tasks: every task, as its saved filter would read them (a query can name completed tasks).
struct QuerySearchReader<Content: View>: View {
    let text: String
    let now: Date
    @ViewBuilder let content: (SearchResultsModel) -> Content
    @Query(SearchScreen.everyTask) private var allTasks: [TaskItem]

    var body: some View {
        content(SearchResultsModel(text: text, tasks: allTasks, now: now))
    }
}

/// The search's tasks for what the field holds once rested: `TextSearchReader` for words, `QuerySearchReader` for a
/// filter query, nothing for nothing.
struct SearchReader<Content: View>: View {
    let text: String
    let now: Date
    @ViewBuilder let content: (SearchResultsModel) -> Content

    var body: some View {
        switch SearchIntent(text, now: now) {
        case .empty:
            content(SearchResultsModel(text: "", tasks: [], now: now))
        case .text(let words, let unfinished):
            TextSearchReader(text: words, unfinishedQuery: unfinished, now: now, content: content)
        case .query:
            QuerySearchReader(text: text, now: now, content: content)
        }
    }
}

/// The Completed section's heading in the results (brief 212): "Completed", in the headers' type.
struct SearchCompletedHeader: View {
    let color: Color

    var body: some View {
        Text(SearchResultsModel.completedHeading)
            .taskSectionHeader(color: color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("searchCompletedSection")
    }
}

/// The row under the results' few completed tasks when more match (brief 212, item 3): "All 41 completed matches". Not a
/// task row (no checkbox, swipe, menu or selection). It opens Completed with the search's words in Completed's own field:
/// in the sidebar where there is one (`openList`), pushed on the tab's stack on the iPhone (`CompletedSearchHandoff`
/// says how the words travel there).
struct SearchAllCompletedRow: View {
    let count: Int
    let text: String
    @Environment(\.openList) private var openList
    /// This row's offer of its words (`CompletedSearchHandoff`), which it alone withdraws.
    @State private var owner = UUID()

    static func words(_ count: Int) -> String { "All \(count) completed matches" }

    var body: some View {
        SwiftUI.Group {
            if let openList {
                Button {
                    // The words shown as it is pressed, and the keyboard with them (the sidebar's field had it).
                    CompletedSearchHandoff.offer(text, by: owner, focus: true)
                    openList(.completed)
                } label: { label(chevron: true) }
                .buttonStyle(.plain)
            } else {
                // The link draws its own chevron. It runs nothing of ours when tapped: the row offers the words it shows,
                // again whenever they change, and takes its offer back when it leaves.
                NavigationLink(value: SidebarItem.completed) { label(chevron: false) }
                    .onAppear { CompletedSearchHandoff.offer(text, by: owner) }
                    .onChange(of: text) { _, new in CompletedSearchHandoff.offer(new, by: owner) }
                    .onDisappear { CompletedSearchHandoff.withdraw(by: owner) }
            }
        }
        .selectionDisabled()
        .moveDisabled(true)
        .deleteDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.words(count))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("searchAllCompleted")
    }

    private func label(chevron: Bool) -> some View {
        HStack(spacing: HITSpacing.s) {
            Text(Self.words(count))
                .font(HITType.body)
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(HITType.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, HITSpacing.s)
        .contentShape(Rectangle())
    }
}
