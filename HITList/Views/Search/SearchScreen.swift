import SwiftUI
import SwiftData
import HITListCore

/// The Mac's search results in the detail column (brief 66), for what is typed in the sidebar's search field:
/// Browse's rule on iPhone (brief 61, `SearchResultsModel`). A filter query lists what its saved filter would, with
/// "Save as filter…" above the rows; other text matches titles and descriptions, completed tasks too. The rows are
/// task rows; clicking one opens its editor as in any list.
struct SearchScreen: View {
    @Environment(\.sidebarSearch) private var search
    @Environment(\.modelContext) private var context
    @Environment(PopoutController.self) private var popouts
    @Query(SearchScreen.everyTask) private var allTasks: [TaskItem]
    @State private var now = Date()
    /// "Save as filter…": the query typed, for the filter editor to name.
    @State private var savingQuery: QueryToSave?
    /// What the results are for: the field's text once it has rested `feedDelay` (review 154, finding 6: every keystroke
    /// searched every task); nil until the first text has rested, when nothing is drawn yet.
    @State private var fed: String?

    /// How long the field rests before the results follow it. The field itself never waits: only this screen reads the
    /// rested text, and only `SearchFeed` reads every keystroke.
    static let feedDelay: Duration = .milliseconds(150)

    /// Every task, oldest first, with what the search reads of each in the same fetch (brief 193): whether a task is a
    /// switch reads its labels, and SwiftData read each task's sub-tasks with a query of its own.
    static var everyTask: FetchDescriptor<TaskItem> {
        var descriptor = FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])
        descriptor.relationshipKeyPathsForPrefetching = [\.labels, \.subtasks]
        return descriptor
    }

    var body: some View {
        let model = SearchResultsModel(text: fed ?? "", tasks: fed == nil ? [] : allTasks, now: now)
        VStack(spacing: 0) {
            if let query = model.query { saveRow(query) }
            if fed == nil {
                // The first keystroke has not rested yet: the screen stays empty rather than saying nothing matches.
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.tasks.isEmpty {
                ContentUnavailableView {
                    Label("No matching tasks", systemImage: "magnifyingglass")
                } description: {
                    Text(model.emptyMessage)
                }
                .frame(maxHeight: .infinity)
            } else {
                List(selection: popouts.selection) {
                    Section {
                        ForEach(model.tasks) { task in
                            TaskRow(task: task, now: now) {
                                Flipboard.completeRow(task, in: context)
                                Task { await NotificationScheduler.reschedule(context: context) }
                            }
                            .tag(task)
                            // The lists' row background: on the Duo's inner display (brief 108) the open result was the
                            // system's bright selection fill, its meta line blue on blue; the Mac keeps its selection.
                            .completionRowBackground(flashing: false)
                        }
                    } header: {
                        Text(model.countLine).taskSectionHeader(color: Theme.secondaryText)
                    }
                }
                #if os(macOS)
                .listStyle(.inset)
                #endif
                .environment(\.defaultMinListHeaderHeight, 0)
                .slateList()
                .accessibilityIdentifier("searchResults")
            }
        }
        // Adding from the results goes to the Inbox, as from Browse. Before `screenChrome`, so the "+" sits last
        // in the toolbar as on every list.
        .quickAddEntry(.inbox)
        .background(Theme.background)
        .navigationTitle("Search")
        .screenChrome {
            ViewOptionsMenu {
                Button { savingQuery = model.query.map(QueryToSave.init) } label: {
                    Label("Save as Filter…", systemImage: "line.3.horizontal.decrease.circle")
                }
                .disabled(model.query == nil)
            }
        } menu: {}
        .sheet(item: $savingQuery) { FilterEditorView(filter: nil, initialQuery: $0.query).slateSheet() }
        // No clock at rest (review 154, finding 3): drawn again at the next moment a result changes by itself.
        .listClock(ListClock.next(after: now, tasks: model.tasks), now: $now)
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82's follow-up: a new zone or day shows at once, not at the next minute
        .onAppear { now = Date() }
        .background(SearchFeed(search: search, fed: $fed))
    }

    /// Above the rows while the field holds a query: "Save as filter…", which opens the filter editor on it to name
    /// it, and what the query means.
    private func saveRow(_ query: String) -> some View {
        Button { savingQuery = QueryToSave(query: query) } label: {
            HStack(spacing: HITSpacing.s) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(Theme.accent)
                Text("Save as filter…")
                    .foregroundStyle(Theme.accent)
                Spacer(minLength: HITSpacing.s)
                if let summary = (try? FilterQuery(query, now: now))?.summary {
                    Text(summary)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .font(HITType.body)
            .padding(.horizontal, HITSpacing.l + HITSpacing.xs)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("saveSearchAsFilter")
    }

    struct QueryToSave: Identifiable {
        let query: String
        var id: String { query }
    }
}

/// Reads every keystroke of the sidebar's field, so `SearchScreen`'s body doesn't: the screen's text follows once the
/// field has rested `SearchScreen.feedDelay`, and at once when it is emptied.
private struct SearchFeed: View {
    let search: SidebarSearch?
    @Binding var fed: String?

    var body: some View {
        let text = search?.text ?? ""
        Color.clear
            .task(id: text) {
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fed = text
                    return
                }
                try? await Task.sleep(for: SearchScreen.feedDelay)
                guard !Task.isCancelled else { return }
                fed = text
            }
            .accessibilityHidden(true)
    }
}
