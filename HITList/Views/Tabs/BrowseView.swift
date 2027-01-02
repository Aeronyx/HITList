#if os(iOS)
import SwiftUI
import SwiftData
import HITListCore

/// The iPhone's Browse, the Mac sidebar as a page: the fourth of the bar (`MobileTab.bar`, round 45; until 1.0.3 it was pushed onto the
/// other pages from the top right). The search field on top,
/// the saved filters as a row of chips under it (brief 61), then the Flipboard, Groups (Inbox first, the default gray Group, then each
/// Group in its color with its open count, Shared Tasks last, brief 64) and Labels, each header with its "+", then
/// Completed and the quick add guide (`lastRows`; Settings is at the top right). A Group or a label swipes left to Delete (brief 73;
/// `SidebarItem.swipesToDelete`), through its menu's path.
/// Who this is sits at the top left (`BrowseProfileButton`, brief 40) and opens the
/// profile menu (`BrowseProfileMenu`, brief 53): Account settings… (the Settings sheet, whose first group is
/// Account), What's New, Send Beta Feedback… and the version.
/// A row pushes its list on Browse's own stack, where the tab bar and the "+" stay. Typing in the search field swaps the sections for
/// matching tasks: a filter query (`#Work`, `@waiting & p1`, `overdue`) filters as a saved filter would, with
/// "Save as filter…" under the field; other text matches titles and notes: the open matches, then at most three completed
/// ones and a row to the rest in Completed (`SearchIntent`, brief 212). A result opens the task popout.
struct BrowseView: View {
    /// The Inbox row's second line: what the Inbox holds (brief 209, review 9: it is not a Group, and "Default Group"
    /// said it was).
    static let inboxSubtitle = "Dated tasks, and tasks with no Group"

    @Environment(\.modelContext) private var context
    @Environment(PopoutController.self) private var popouts
    @Query(sort: \SavedFilter.sortOrder) private var filters: [SavedFilter]
    @Query(sort: \Project.sortOrder) private var projects: [Project]
    @Query(sort: \TaskLabel.name) private var labels: [TaskLabel]

    @State private var search = ""
    /// What the results are for: the field's text once it has rested `SearchScreen.feedDelay` (review 154, finding 6),
    /// at once when it is emptied. The field follows every keystroke; the results, and their query of every task
    /// (`BrowseSearchResults`), only this.
    @State private var fed = ""
    /// The Groups' and labels' counts, kept between saves rather than worked out in the body (review 154, finding 1).
    @State private var counts = SidebarCountsModel()
    @State private var now = Date()
    @State private var editingFilter: SavedFilter?
    @State private var creatingFilter = false
    /// "Save as filter…": the query typed in the search field, for the filter editor to name.
    @State private var savingQuery: QueryToSave?
    @State private var editingProject: Project?
    @State private var creatingProject = false
    /// The question before deleting a Group with tasks (brief 57).
    @State private var deletingProject: GroupDeletion?
    /// The question before deleting a label on tasks (round 32).
    @State private var deletingLabel: LabelDeletion?
    @State private var editingLabel: TaskLabel?
    @State private var creatingLabel = false
    @State private var settingsRequest: SettingsSheetRequest?
    /// Each one puts the caret in the search field.
    @State private var searches = 0
    /// Where the island stands upright (the Duo's outer display) the profile, the bolt and the pill share the large
    /// title's row: the profile is its picture alone there, so "Browse" keeps the size every other title has.
    @Environment(\.islandPlacement) private var islandPlacement
    /// The shell: Browse pressed again in the bar, and the way to the Flipboard's page.
    @Environment(\.mobileChrome) private var mobileChrome
    /// The bar's width, for what fits beside the pill (`BrowseProfileButton.room`). Nil until the screen is laid out.
    @State private var barWidth: CGFloat?

    /// What the field holds, once rested: nothing, words to find, or a filter query (`SearchIntent`, brief 61).
    private var intent: SearchIntent { SearchIntent(fed, now: now) }

    var body: some View {
        let intent = intent
        VStack(spacing: 0) {
            HITField("Search or filter: #Work, p1", text: $search, systemImage: "magnifyingglass", clearable: true,
                     focusRequests: searches)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                // On the cards' edges (the system's margin: 16 pt on an iPhone 16, 20 on the Duo's outer display, where
                // the field sat 4 pt outside the cards on the left and 15 inside them on the right; brief 106).
                .listMarginPadding()
                .padding(.top, HITSpacing.xs)
                .padding(.bottom, HITSpacing.s)
                .accessibilityIdentifier("browseSearch")
            switch intent {
            case .empty:
                sections
            case .query(let query):
                saveRow(query)
                BrowseSearchResults(text: fed, now: now)
            case .text:
                BrowseSearchResults(text: fed, now: now)
            }
        }
        .task(id: search) {
            if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fed = search
                return
            }
            try? await Task.sleep(for: SearchScreen.feedDelay)
            guard !Task.isCancelled else { return }
            fed = search
        }
        .onChange(of: mobileChrome?.pages?.browsePresses) { _, _ in pressedAgain() }
        .background(Theme.background)
        // Search results' rows on the field's and the large title's edge (brief 99); the cards keep the system's insets.
        .followsSystemListMargin()
        .navigationTitle("Browse")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            // Where the controls stand in the title's row the picture is the first of them (`titleRowLeading`).
            if !islandPlacement.isSide, profileRoom >= BrowseProfileButton.pictureWidth { profileItem }
        }
        .screenChrome {
            Menu {
                Button { creatingProject = true } label: { Label("New Group…", systemImage: "circle.fill") }
                Button { creatingLabel = true } label: { Label("New Label…", systemImage: "tag") }
                Button { creatingFilter = true } label: { Label("New Filter…", systemImage: "line.3.horizontal.decrease.circle") }
            } label: {
                PillIcon(title: "New", systemImage: "folder.badge.plus").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .help("New Group, label or filter")
            .accessibilityIdentifier("browseNew")
        } menu: {}
        // The Duo's outer display (brief 115): the picture in the title row's item, at the bolt's gap from it, where the
        // system set it apart as an item of its own, 23 pt from the bolt against the bolt's 7 from the pill.
        // The menu's frame reaches 4 pt past the picture on each side (36 pt for its 28; XCUITest reads it), so it gives
        // those 4 back on the bolt's side: picture to bolt and bolt to pill are then the same 7 pt as drawn.
        .environment(\.titleRowLeading, islandPlacement.isSide ? AnyView(profileButton.padding(.trailing, -4)) : nil)
        // Adding from Browse itself goes to the Inbox; a pushed Group or label sets its own context.
        .quickAddEntry(.inbox, showsButton: false)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .onAppear { now = Date() }
        .task { counts.start(context, labels: true) }
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82's follow-up: a new zone or day shows at once, not at the next minute
        .sheet(item: $settingsRequest) { request in SettingsView(page: request.page).slateSheet() }
        .sheet(isPresented: $creatingFilter) { FilterEditorView(filter: nil).slateSheet() }
        .sheet(item: $editingFilter) { FilterEditorView(filter: $0).slateSheet() }
        .sheet(item: $savingQuery) { FilterEditorView(filter: nil, initialQuery: $0.query).slateSheet() }
        .sheet(isPresented: $creatingProject) { ProjectEditorView(project: nil).slateSheet() }
        .sheet(item: $editingProject) { ProjectEditorView(project: $0).slateSheet() }
        .sheet(isPresented: $creatingLabel) { LabelEditorView(label: nil).slateSheet() }
        .sheet(item: $editingLabel) { LabelEditorView(label: $0).slateSheet() }
    }

    /// Browse pressed in the bar while it is on show: a step back toward how it opens each time, and once there into the search field,
    /// so no press is for nothing. What was searched for goes first, then the page goes to its top.
    private func pressedAgain() {
        if !search.isEmpty {
            search = ""
        } else if !PagePlaces.shared.isAtTheTop {
            PagePlaces.shared.pressedAgain()
        } else {
            searches += 1
        }
    }

    // MARK: - Profile

    /// How wide the profile may be: its picture alone in the Duo's title row, and until the bar has been measured.
    private var profileRoom: CGFloat {
        guard !islandPlacement.isSide, let barWidth else { return BrowseProfileButton.pictureWidth }
        return BrowseProfileButton.room(barWidth: barWidth)
    }

    /// Top left, the picture on the edge the title and the search field share: the button gives back its own room for the finger there.
    /// Plain on iOS 26 (outside the toolbar's shared glass), like the sync bolt.
    @ToolbarContentBuilder
    private var profileItem: some ToolbarContent {
        let button = profileButton.padding(.leading, -HITSpacing.xs)
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarLeading) { button }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { button }
        }
    }

    /// The profile menu (brief 53): Account settings…, What's New, Send Beta Feedback… and the version.
    private var profileButton: some View {
        BrowseProfileMenu(room: profileRoom) { settingsRequest = SettingsSheetRequest(page: .account) }
            .accessibilityIdentifier("browse-profile")
    }

    // MARK: - Sections

    private var sections: some View {
        List {
            // The saved filters, right under the field (brief 61), as the header of a section with no rows: inside
            // the list, since a second scroll view above it took the large title's room from the list (a 170 pt
            // gap), and a header, since a row's rounded mask cut into the first chip.
            Section {
            } header: {
                filterChips
                    .listRowInsets(EdgeInsets())
                    .textCase(nil)
            }
            .listSectionSpacing(HITSpacing.s)

            // The Flipboard, the sidebar's row (round 45): the page that has no button of its own in the bar.
            Section {
                button(id: "browse-flipboard") { mobileChrome?.pages?.show(.flipboard) } label: {
                    BrowseRow(title: MobileTab.flipboard.title, symbol: MobileTab.flipboard.symbol, tint: Theme.accent)
                }
            }

            Section {
                link(.inbox) {
                    BrowseRow(title: "Inbox", symbol: "tray.fill", tint: Theme.secondaryText,
                              count: counts.inbox + SharedRows.shared.inboxCount(), subtitle: Self.inboxSubtitle)
                }
                ForEach(projects) { project in
                    link(.project(project.id)) {
                        BrowseRow(title: project.name, symbol: "circle.fill", tint: Color(itemHex: project.colorHex),
                                  count: counts.group(project.id), smallIcon: true)
                    }
                    .contextMenu {
                        Button("Edit Group…") { editingProject = project }
                        Button("Delete", role: .destructive) { askToDelete(project) }
                    }
                    // Swipe left: the same Delete, so a Group with tasks still asks (brief 73).
                    .modifier(SwipeToDelete(item: .project(project.id)) { askToDelete(project) })
                    .groupDeletionDialog($deletingProject, for: project) { delete($0) }
                }
                // Long-press and drag a Group to a new place (brief 57), as in the Mac sidebar.
                .onMove { from, to in GroupReorder.move(projects, from: from, to: to) }
                // Shared Tasks, the forced Group, always last (brief 64).
                link(.sharedTasks) {
                    BrowseRow(title: SharedTasksGroup.name, symbol: "circle.fill", tint: Color(hex: SharedTasksGroup.colorHex),
                              count: SharedRows.shared.openCount, smallIcon: true)
                }
                .accessibilityIdentifier("browse-shared-tasks")
            } header: {
                // The lists' one header (brief 99); the list puts it on the rows' edge.
                HITSectionHeader("Groups", inset: 0, addLabel: "Add Group") { creatingProject = true }
            } footer: {
                guidance(GroupGuidance.group)
            }

            Section {
                if labels.isEmpty { emptyRow("No labels yet") }
                ForEach(labels) { label in
                    link(.label(label.id)) {
                        BrowseRow(title: label.name, symbol: "tag.fill", tint: Color(itemHex: label.colorHex),
                                  count: counts.label(label.id))
                    }
                    .contextMenu {
                        Button("Edit Label…") { editingLabel = label }
                        if LabelDeletion.canDelete(label) { Button("Delete", role: .destructive) { askToDelete(label) } }
                    }
                    // Swipe left deletes it, as its menu does (brief 73): a label on tasks asks first (round 32).
                    .modifier(SwipeToDelete(item: .label(label.id)) { askToDelete(label) })
                    .labelDeletionDialog($deletingLabel, for: label) { delete($0) }
                }
            } header: {
                // The lists' one header (brief 99); the list puts it on the rows' edge.
                HITSectionHeader("Labels", inset: 0, addLabel: "Add Label") { creatingLabel = true }
            } footer: {
                guidance(GroupGuidance.label)
            }

            Section {
                ForEach(Self.lastRows, id: \.self) { row in
                    switch row {
                    case .completed:
                        link(.completed) { BrowseRow(title: row.title, symbol: row.symbol, tint: Theme.accent) }
                    case .quickAddGuide:
                        // Brief 98: the quick add guide is a page of the Settings sheet, opened straight on it.
                        button(id: "browse-quick-add-guide") { settingsRequest = SettingsSheetRequest(page: .quickAddGuide) } label: {
                            BrowseRow(title: row.title, symbol: row.symbol, tint: Theme.secondaryText)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        // The chips sit just under the field, not a grouped list's full top gap away. `.automatic`, the placement
        // `MobileShell` sets its bottom margin for: a `.scrollContent` margin here (0.8.1 to 0.9.0) took the place of
        // the shell's whole margin for this list, so its last row ended behind the island and the "+" (brief 73).
        .contentMargins(.top, 0, for: .automatic)
        // Where it was left, as every page of the bar.
        .keepsPlace(.browse, now: now) { [groups = projects.map(\.id), labels = labels.map(\.id)] in Self.places(groups: groups, labels: labels) }
        .modifier(CardsClearTheBarColumn())
        .slateList()
        .scrollDismissesKeyboard(.immediately)
    }

    /// The list's sections and rows as `sections` draws them, for `keepsPlace`.
    static func places(groups: [UUID], labels: [UUID]) -> [PlaceSection] {
        let groupRows: [String] = ["inbox"] + groups.map(\.uuidString) + ["shared"]
        let labelRows: [String] = labels.isEmpty ? ["none"] : labels.map(\.uuidString)
        return [PlaceSection(id: "filters", rows: []), PlaceSection(id: "flipboard", hasHeader: false, rows: ["flipboard"]),
                PlaceSection(id: "groups", rows: groupRows), PlaceSection(id: "labels", rows: labelRows),
                PlaceSection(id: "last", hasHeader: false, rows: lastRows.map(\.title))]
    }

    // MARK: - Filters in the search field (brief 61)

    /// The saved filters as chips under the search field: a tap opens the filter's list, a long press offers
    /// Edit… and Delete, the "+" at the end makes a new one. (The Mac keeps its sidebar's Filters section.)
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: HITSpacing.s) {
                ForEach(filters) { filter in
                    NavigationLink(value: SidebarItem.filter(filter.id)) {
                        HITChipLabel(filter.name, systemImage: "line.3.horizontal.decrease.circle.fill",
                                     tint: Color(itemHex: filter.colorHex))
                            .padding(.vertical, HITSpacing.s)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { editingFilter = filter } label: { Label("Edit Filter…", systemImage: "pencil") }
                        Button(role: .destructive) { context.delete(filter); try? context.save() } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .accessibilityLabel("\(filter.name) filter")
                }
                Button { creatingFilter = true } label: {
                    HITChipLabel(filters.isEmpty ? "New Filter" : "", systemImage: "plus")
                        .padding(.vertical, HITSpacing.s)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New Filter")
                .accessibilityIdentifier("newFilterChip")
            }
        }
        // Chips scroll past the cards' margins to the screen's edges, starting in line with the cards, and stop at the
        // safe area (`ChipsReachTheSafeArea`).
        .modifier(ChipsReachTheSafeArea())
        .accessibilityIdentifier("filterChips")
    }

    /// Under the field while it holds a query: what the query means, and "Save as filter…", which opens the
    /// filter editor on it to name it.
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
            .font(HITType.subheadlineMedium)
            .padding(.horizontal, HITSpacing.l + HITSpacing.xs)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("saveSearchAsFilter")
    }

    struct QueryToSave: Identifiable {
        let query: String
        var id: String { query }
    }

    /// The last section's rows, in order.
    enum LastRow: Hashable {
        case completed, quickAddGuide

        var title: String {
            switch self {
            case .completed: "Completed"
            case .quickAddGuide: QuickAddGuide.rowTitle
            }
        }

        var symbol: String {
            switch self {
            case .completed: "checkmark.circle"
            case .quickAddGuide: QuickAddGuide.systemImage
            }
        }
    }

    /// Settings stood under them until 1.0.3: it is at the top right of every page.
    static let lastRows: [LastRow] = [.completed, .quickAddGuide]

    private func link<Label: View>(_ item: SidebarItem, @ViewBuilder label: () -> Label) -> some View {
        NavigationLink(value: item) { label() }
            .slateRow()
    }

    /// A row that opens something else than a list of this stack; it looks as those that do, their chevron to the pixel (the system
    /// draws it at the text's size, small and semibold, a hair before the row's end).
    private func button<Label: View>(id: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            HStack {
                label()
                Image(systemName: "chevron.forward")
                    .font(.system(.body, weight: .semibold))
                    .imageScale(.small)
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
                    .padding(.trailing, 5.0 / 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .slateRow()
        .accessibilityIdentifier(id)
    }

    /// What a Group or a label is, under its section (brief 57).
    private func guidance(_ text: String) -> some View {
        Text(text)
            .font(HITType.caption)
            .foregroundStyle(Theme.secondaryText)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(HITType.subheadline)
            .foregroundStyle(Theme.secondaryText)
            .slateRow()
    }

    // MARK: - Deleting

    /// A Group with tasks asks first; an empty one goes at once. From its menu and from a swipe.
    private func askToDelete(_ project: Project) {
        switch GroupDeletion.request(for: project) {
        case .ask(let question): deletingProject = question
        case .now: delete(project)
        }
    }

    private func delete(_ project: Project) {
        context.delete(project); try? context.save()
    }

    /// A label on tasks asks first; one on none goes at once. Flipboard's own label is never deleted.
    private func askToDelete(_ label: TaskLabel) {
        guard LabelDeletion.canDelete(label) else { return }
        if let question = LabelDeletion(label: label) { deletingLabel = question } else { delete(label) }
    }

    private func delete(_ label: TaskLabel) {
        context.delete(label); try? context.save()
    }
}

/// Browse's top left: the profile's avatar and name, small. A name too wide for the space before the pill
/// shows its first word, then only the avatar; before a name is set, the empty avatar and "Add your name"
/// (or "Add name" where that doesn't fit).
struct BrowseProfileButton: View {
    /// How wide the button may be (`room`). In the large title's row on the Duo's outer display that is the picture alone,
    /// whatever the name (round 21): a name beside it made the system shrink "Browse" to three quarters of every other title.
    var room: CGFloat = pictureWidth
    @Query private var profiles: [Profile]

    static let avatarSize: CGFloat = 28
    /// The button with its picture alone: a little room for the finger either side of it.
    static let pictureWidth = avatarSize + 2 * HITSpacing.xs

    /// What a bar `width` wide has for the button before the bolt and the two controls. Where it is wider the
    /// system folds the gear away into a "…": iOS 27 leaves the bar alone from 14 pt before the bolt on, iOS 26 wants more. With 17 to
    /// 19 pt there it folded one of 1.0.3's three controls on every iPhone, with 68 none (GitHub, 2026-12-30), so 68 it is.
    /// A first name fits on every iPhone, and beside Display Zoom's narrowest bar (320 pt) a very short one.
    static func room(barWidth width: CGFloat) -> CGFloat {
        let margin: CGFloat = width < 414 ? 16 : 20, gapBeforeBolt: CGFloat = 68
        // The bolt's slot, then the pill's controls, the last of which ends 4 pt before the capsule does.
        let controls = 36 + 2 * PillGlyph.spacing + 4
        return width - 2 * margin - gapBeforeBolt - controls
    }

    /// Before a name is set, longest first.
    static let prompts = [ProfileMenuModel.addNamePrompt, "Add name"]
    static let font = HITType.subheadlineSemibold

    enum Fit: Equatable {
        case name(String)
        case prompt(String)
        case avatarOnly

        var text: String? {
            switch self {
            case .name(let text), .prompt(let text): text
            case .avatarOnly: nil
            }
        }

        var isPrompt: Bool { if case .prompt = self { true } else { false } }
    }

    /// The whole name if it fits in `maxWidth`, else its first word, else nothing beside the avatar. Without a
    /// name, the longest prompt that fits.
    static func fit(name raw: String?, maxWidth: CGFloat, width: (String) -> CGFloat) -> Fit {
        guard let name = ProfileMenuModel.displayName(raw) else {
            return prompts.first { width($0) <= maxWidth }.map(Fit.prompt) ?? .avatarOnly
        }
        if width(name) <= maxWidth { return .name(name) }
        if let first = name.split(whereSeparator: \.isWhitespace).first.map(String.init),
           first != name, width(first) <= maxWidth {
            return .name(first)
        }
        return .avatarOnly
    }

    /// The width of `text` in the button's font (Inter SemiBold at the subheadline size).
    static func textWidth(_ text: String) -> CGFloat {
        let size = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 15)
        let font = UIFont(name: HITFont.postScriptName(.semibold), size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    var body: some View {
        // This iCloud account's profile; a record from another account is hidden (session 42).
        let profile = ProfileStore.shown(profiles)
        let fit = Self.fit(name: profile?.displayName, maxWidth: room - Self.pictureWidth - HITSpacing.s, width: Self.textWidth)
        HStack(spacing: HITSpacing.s) {
            ProfileAvatarView(imageData: profile?.avatarData, name: ProfileMenuModel.displayName(profile?.displayName) ?? "",
                              size: Self.avatarSize)
            if let text = fit.text {
                Text(text)
                    .font(Self.font)
                    .foregroundStyle(fit.isPrompt ? Theme.secondaryText : HITColor.text)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, HITSpacing.xs)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ProfileMenuModel.accessibilityLabel(forName: profile?.displayName))
    }
}

/// A Browse row: colored icon, name, and the open count on the right.
private struct BrowseRow: View {
    let title: String
    let symbol: String
    let tint: Color
    var count = 0
    var subtitle: String?
    var smallIcon = false

    var body: some View {
        HStack(spacing: HITSpacing.m) {
            Image(systemName: symbol)
                .font(.system(size: smallIcon ? 11 : 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).foregroundStyle(HITColor.text).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(HITType.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: HITSpacing.s)
            if count > 0 {
                Text("\(count)")
                    .font(HITType.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Browse's results for what the field holds once rested (`SearchReader`): the tasks are read here, so Browse itself
/// no longer reads them on each save while nothing is being searched (review 154, finding 2). Plain text reads the open
/// tasks and only the completed matches it shows (brief 212); a filter query reads every task, as its saved filter would.
private struct BrowseSearchResults: View {
    let text: String
    let now: Date

    var body: some View {
        SearchReader(text: text, now: now) { SearchResults(model: $0, now: now) }
    }
}

/// Browse search results: the open matches under their count, then (brief 212) at most three completed ones, struck
/// through, under "Completed", and when more match, the row to all of them in Completed. Selecting a row opens the task
/// popout; its checkbox shows the lists' toast with Undo.
private struct SearchResults: View {
    let model: SearchResultsModel
    let now: Date
    @Environment(\.modelContext) private var context
    @Environment(PopoutController.self) private var popouts
    @State private var toggles = SearchToggles()

    var body: some View {
        SwiftUI.Group {
            if model.isEmpty {
                ContentUnavailableView {
                    Label("No matching tasks", systemImage: "magnifyingglass")
                } description: {
                    Text(model.emptyMessage)
                }
                .frame(maxHeight: .infinity)
            } else {
                List(selection: popouts.selection) {
                    if !model.tasks.isEmpty {
                        Section {
                            ForEach(model.tasks) { row($0) }
                        } header: {
                            Text(model.countLine)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    if !model.completed.isEmpty {
                        Section {
                            ForEach(model.completed) { row($0) }
                            if model.leadsToCompleted {
                                SearchAllCompletedRow(count: model.completedCount, text: model.text)
                                    .slateRow()
                            }
                        } header: {
                            Text(SearchResultsModel.completedHeading)
                                .foregroundStyle(Theme.secondaryText)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("searchCompletedSection")
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .modifier(CardsClearTheBarColumn())
                .slateList()
                .scrollDismissesKeyboard(.immediately)
            }
        }
        // Completing or reopening a result: the lists' toast with Undo (brief 212, item 7), drawn by the host beside "+".
        .completionToast(toggles.message, onUndo: { toggles.undo(in: context) }, onDismiss: { toggles.dismiss() })
    }

    private func row(_ task: TaskItem) -> some View {
        TaskRow(task: task, now: now) { toggles.toggle(task, in: context) }
            .tag(task)
            .slateRow()
    }
}

/// Browse's filter chips draw past their scroll view by the list's margin each side, to the safe area's edges: the
/// screen's on most phones, as before, but never under a bar beside the screen (brief 99: on the Duo's outer display
/// they scrolled under the trailing status bar). The list's margin is its cards' (the system's, `followsSystemListMargin`).
private struct ChipsReachTheSafeArea: ViewModifier {
    @Environment(\.listMargin) private var margin
    /// Beside the system's bar column the chips stop at the cards' edge, faded there, rather than running under the battery
    /// ring (brief 106).
    @Environment(\.barColumnSide) private var column
    /// Whether chips lie beyond either end of what shows: that end fades (brief 115: never a hard cut through a word,
    /// at the bar column or the screen's edge); an end with nothing beyond it is drawn whole.
    @State private var beyond = ChipsBeyond(leading: false, trailing: true)

    func body(content: Content) -> some View {
        // How far past the scroll view's frame the chips may draw: to the screen's edge, never into the column.
        let leadingReach = column.stops == .leading ? 0 : margin
        let trailingReach = column.stops == .trailing ? 0 : margin
        content
            .scrollClipDisabled()
            .onScrollGeometryChange(for: ChipsBeyond.self) { geometry in
                ChipsBeyond(leading: geometry.visibleRect.minX > 1,
                            trailing: geometry.visibleRect.maxX < geometry.contentSize.width - 1)
            } action: { _, now in
                beyond = now
            }
            .mask {
                HStack(spacing: 0) {
                    end(.leading, fades: beyond.leading)
                    Rectangle()
                    end(.trailing, fades: beyond.trailing)
                }
                .padding(.leading, -leadingReach)
                .padding(.trailing, -trailingReach)
            }
    }

    /// The chips fade out over an end's last points, so what is cut there reads as "more this way".
    @ViewBuilder
    private func end(_ edge: HorizontalEdge, fades: Bool) -> some View {
        if fades {
            LinearGradient(colors: [.black, .clear], startPoint: edge == .trailing ? .leading : .trailing,
                           endPoint: edge == .trailing ? .trailing : .leading)
                .frame(width: BrowseChipMetrics.fade)
        } else {
            Rectangle().frame(width: BrowseChipMetrics.fade)
        }
    }
}

private struct ChipsBeyond: Equatable {
    var leading: Bool
    var trailing: Bool
}

/// Beside the Duo's bar column (brief 106) the system sets an inset-grouped card's trailing edge on the column itself, 3 pt
/// from the island, against the 20 pt it leaves on the other side: the cards (and the chips over them) keep the list's
/// margin on both, the search field's edges. The list stops there (a content margin moved nothing).
private struct CardsClearTheBarColumn: ViewModifier {
    @Environment(\.barColumnSide) private var column
    @Environment(\.listMargin) private var margin

    func body(content: Content) -> some View {
        if let edge = column.stops {
            content.padding(edge, margin)
        } else {
            content
        }
    }
}

/// Browse's saved filters beside the Duo's bar column (brief 106).
enum BrowseChipMetrics {
    /// The width over which the row of chips fades out at an end with more beyond it (the column's side, or the screen's
    /// edge): 24 left the next chip's first letter cut in two on the Duo (brief 115).
    static let fade: CGFloat = 40
}
#endif
