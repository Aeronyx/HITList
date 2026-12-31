import SwiftUI
import SwiftData
import HITListCore

/// The Mac's search results in the detail column (brief 66), for what is typed in the sidebar's search field:
/// Browse's rule on iPhone (brief 61, `SearchResultsModel`). A filter query lists what its saved filter would, with
/// "Save as filter…" above the rows; other text matches titles and descriptions: the open matches, then at most three
/// completed ones and, when more match, a row to them all in Completed (brief 212). The rows are task rows; clicking one
/// opens its editor as in any list, and its checkbox shows the lists' toast with Undo.
struct SearchScreen: View {
    @Environment(\.sidebarSearch) private var search
    @Environment(\.modelContext) private var context
    @Environment(PopoutController.self) private var popouts
    @State private var now = Date()
    /// A result's checkbox and the toast it shows (brief 212, item 7).
    @State private var toggles = SearchToggles()
    #if os(macOS)
    /// The table knows how tall its rows are before it draws one.
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault
    #endif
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
        let query = SearchIntent(fed ?? "", now: now).query
        VStack(spacing: 0) {
            if let query { saveRow(query) }
            if let fed {
                // Plain text reads the open tasks and only the completed matches it shows (brief 212); a query, every task.
                SearchReader(text: fed, now: now) { model in results(model) }
            } else {
                // The first keystroke has not rested yet: the screen stays empty rather than saying nothing matches.
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Completing or reopening a result: the lists' toast with Undo (brief 212, item 7).
        .completionToast(toggles.message, onUndo: { toggles.undo(in: context) }, onDismiss: { toggles.dismiss() })
        // Adding from the results goes to the Inbox, as from Browse. Before `screenChrome`, so the "+" sits last
        // in the toolbar as on every list.
        .quickAddEntry(.inbox)
        .background(Theme.background)
        .navigationTitle("Search")
        .screenChrome {
            ViewOptionsMenu {
                Button { savingQuery = query.map(QueryToSave.init) } label: {
                    Label("Save as Filter…", systemImage: "line.3.horizontal.decrease.circle")
                }
                .disabled(query == nil)
            }
        } menu: {}
        .sheet(item: $savingQuery) { FilterEditorView(filter: nil, initialQuery: $0.query).slateSheet() }
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82's follow-up: a new zone or day shows at once, not at the next minute
        .onAppear { now = Date() }
        .background(SearchFeed(search: search, fed: $fed))
    }

    /// The results for the rested text: the open matches (or a query's tasks) under their count, then plain text's few
    /// completed matches under "Completed" and, when more match, the row to them all (brief 212).
    @ViewBuilder
    private func results(_ model: SearchResultsModel) -> some View {
        SwiftUI.Group {
            if model.isEmpty {
                ContentUnavailableView {
                    Label("No matching tasks", systemImage: "magnifyingglass")
                } description: {
                    Text(model.emptyMessage)
                }
                .frame(maxHeight: .infinity)
            } else {
                list(model)
                    // A filter's tasks by date, a text's open matches by priority.
                    .taskRowTools(sortedBy: model.query == nil ? .priority : .date)
                    .accessibilityIdentifier("searchResults")
            }
        }
        // No clock at rest (review 154, finding 3): drawn again at the next moment a result changes by itself.
        .listClock(ListClock.next(after: now, tasks: model.tasks), now: $now)
    }

    #if os(macOS)
    /// The Mac's own table (`TaskTable`).
    @ViewBuilder
    private func list(_ model: SearchResultsModel) -> some View {
        #if DEBUG
        if TaskTableRecord.usesTheSystemsList { systemList(model) } else { table(model) }
        #else
        table(model)
        #endif
    }

    private func table(_ model: SearchResultsModel) -> some View {
        var lines = [TaskTableLine]([model.tasks, model.completed].enumerated().filter { !$1.isEmpty }.map { section, tasks in
            (.header("\(section)", section: section, kind: "words"), tasks.map { .row(.own($0), section: section) })
        })
        if !model.completed.isEmpty, model.leadsToCompleted { lines.append(.foot) }
        // The system's own insets of a row that names none.
        let rows = TaskTableRows(style: { _ in TaskRowStyle(compact: compactRows, now: now) }, footInsets: EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        return TaskTable(lines: lines, selection: popouts.listSelection, rows: rows) { line in
            switch line {
            case .header(_, let section, _): header(of: section, model)
            case .row(let row, _): if let task = row.ownTask { self.row(task) }
            case .foot: allCompleted(model)
            case .gap, .event, .add: EmptyView()
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }
    #else
    private func list(_ model: SearchResultsModel) -> some View { systemList(model) }
    #endif

    #if os(iOS) || DEBUG
    private func systemList(_ model: SearchResultsModel) -> some View {
        List(selection: popouts.selection) {
            if !model.tasks.isEmpty {
                Section {
                    ForEach(model.tasks) { listRow($0) }
                } header: {
                    header(of: 0, model)
                }
            }
            if !model.completed.isEmpty {
                Section {
                    ForEach(model.completed) { listRow($0) }
                    if model.leadsToCompleted {
                        allCompleted(model)
                            .completionRowBackground(flashing: false)
                    }
                } header: {
                    header(of: 1, model)
                }
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #endif
        .environment(\.defaultMinListHeaderHeight, 0)
        .slateList()
    }

    private func listRow(_ task: TaskItem) -> some View {
        row(task)
            .tag(task)
            .dragsTask(task)
            // The lists' row background: on the Duo's inner display (brief 108) the open result was the system's bright
            // selection fill, its meta line blue on blue; the Mac keeps its selection.
            .completionRowBackground(flashing: false)
    }
    #endif

    @ViewBuilder
    private func header(of section: Int, _ model: SearchResultsModel) -> some View {
        if section == 0 {
            Text(model.countLine).taskSectionHeader(color: Theme.secondaryText)
        } else {
            SearchCompletedHeader(color: Theme.secondaryText)
        }
    }

    private func allCompleted(_ model: SearchResultsModel) -> some View { SearchAllCompletedRow(count: model.completedCount, text: model.text) }

    private func row(_ task: TaskItem) -> some View { TaskRow(task: task, now: now) { toggles.toggle(task, in: context) } }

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
