import XCTest
import SwiftUI
import SwiftData
import OSLog
import HITListCore
@testable import HITList

/// Round 43: a page is built once when it is opened, and of its rows only those on screen. Both had been lost without a sign but
/// slowness: George, "moving between pages using the bottom bar is quite slow".
@MainActor
final class PageBuildingTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        let home = Project(name: "Home"), errand = TaskLabel(name: "errand")
        context.insert(home)
        context.insert(errand)
        let today = Calendar.current.startOfDay(for: Date())
        for n in 0..<40 { context.insert(TaskItem(title: "Task \(n)", notes: n % 3 == 0 ? "Words" : "", priority: 1 + n % 4, dueDate: today, project: home, labels: [errand])) }
        for n in 0..<40 {
            let done = TaskItem(title: "Done \(n)", project: home)
            (done.isCompleted, done.completedAt) = (true, Date())
            context.insert(done)
        }
        try context.save()
    }

    /// SwiftUI can't tell that a `Binding` to something outside a page has not changed, so a page that holds one is drawn again with
    /// all its rows at every step of its coming up, and once more as it is left (`PopoutController.selectedTask`).
    func testNoPageHoldsABindingToSomethingOutsideIt() {
        var pages: [any View] = [InboxView(), UpcomingView(), FlipboardView(), TaskListView(selection: .today)]
        #if os(iOS)
        pages.append(BrowseView())
        #endif
        for page in pages {
            let held = Mirror(reflecting: page).children.map { (name: $0.label ?? "?", type: String(describing: type(of: $0.value))) }
            XCTAssertFalse(held.isEmpty)
            for property in held where property.type.hasPrefix("Binding<") { XCTFail("\(type(of: page)) holds \(property.name), a \(property.type)") }
        }
    }

    /// With a menu and swipes on a row, a branch or a pop-up beside them on its outside keeps SwiftUI from telling that the row is
    /// one view, and it builds every row of the list to count them (`TaskRowBox`). It says so itself, by the name of what the rows
    /// are made from, when `LogForEachSlowPath` is set (`HITListApp.init` sets it under test).
    func testSwiftUICountsAListsRowsWithoutBuildingThem() throws {
        let group = try XCTUnwrap(context.fetch(FetchDescriptor<Project>()).first), label = try XCTUnwrap(context.fetch(FetchDescriptor<TaskLabel>()).first)
        let began = Date()
        // A list whose rows can't be counted, to know that SwiftUI says so here.
        struct Known: Identifiable { let id: Int }
        show(List { ForEach((0..<5).map(Known.init)) { AnyView(Text("\($0.id)")) } })
        // Sorted by hand too: the Inbox the second time, and the Group.
        defer { for key in [Preferences.inboxSort, Preferences.groupsByHand] { AppGroup.defaults.removeObject(forKey: key) } }
        for (index, item) in [SidebarItem.inbox, .today, .completed, .project(group.id), .label(label.id), .upcoming, .inbox, .project(group.id)].enumerated() {
            if index == 6 {
                AppGroup.defaults.set(ListSort.manual.rawValue, forKey: Preferences.inboxSort)
                AppGroup.defaults.set(group.id.uuidString, forKey: Preferences.groupsByHand)
            }
            show(NavigationStack { ListScreen(item: item) }.environment(PopoutController()).modelContainer(container)) { root in
                #if os(macOS)
                if item == .upcoming { return } // the Mac's is a board, whose cards are no list's rows
                #endif
                XCTAssertGreaterThan(Self.rowsOnScreen(in: root), 5, "\(item) shows its rows")
            }
        }
        let said = try OSLogStore(scope: .currentProcessIdentifier)
            .getEntries(at: OSLogStore(scope: .currentProcessIdentifier).position(date: began), matching: NSPredicate(format: "subsystem == %@", "com.apple.SwiftUI"))
            .map(\.composedMessage).filter { $0.contains("Unable to determine number of views per element") }
        // The store also hands over what an earlier test's page said (the Flipboard's tiles, which are no list): from the known one on.
        let known = try XCTUnwrap(said.lastIndex { $0.contains("Array<Known>") }, "SwiftUI says which lists it can't count: \(said)")
        for line in said[known...] where line.contains("Array<TaskItem>") || line.contains("Array<ListRow<") { XCTFail(line) }
    }

    #if os(macOS)
    private typealias PlatformView = NSView
    #else
    private typealias PlatformView = UIView
    #endif

    private static func all(_ view: PlatformView) -> [PlatformView] { [view] + view.subviews.flatMap(all) }

    /// The rows its longest list has on screen.
    private static func rowsOnScreen(in root: PlatformView) -> Int {
        #if os(macOS)
        all(root).compactMap { $0 as? NSTableView }.map { $0.rows(in: $0.visibleRect).length }.max() ?? 0
        #else
        all(root).compactMap { ($0 as? UICollectionView)?.visibleCells.count }.max() ?? 0
        #endif
    }

    private func show(_ view: some View) { show(view) { _ in } }

    private func show(_ view: some View, while check: (PlatformView) throws -> Void) rethrows {
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        spin()
        try check(host)
        window.contentView = nil
        window.close()
        #else
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return XCTFail("no scene") }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        spin()
        try check(window)
        window.isHidden = true
        window.rootViewController = nil
        #endif
        spin()
    }

    private func spin() {
        let end = Date().addingTimeInterval(0.3)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// Your own tasks are given to a list as they are, in their order; a shared one among them is never left out.
    func testASharedTaskIsNeverLostAmongYourOwn() throws {
        let tasks = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)])).prefix(3)
        let own = tasks.map { TaskListRow.own($0) }
        typealias Rows = ListRowsForEach<EmptyView, EmptyView>
        XCTAssertEqual(Rows.ownTasks(own)?.map(\.id), tasks.map(\.id))
        XCTAssertEqual(Rows.ownTasks([])?.count, 0)
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let trip = try store.createList(title: "Trip", colorHex: "#F2A65A"), shared = try store.addTask(to: trip.id, title: "Tickets", due: nil)
        XCTAssertNil(Rows.ownTasks(own + [.shared(SharedRow(task: shared, list: trip, people: []))]), "then each row says which it is")
    }

    /// The row of the open task is lit, and lets go when it is closed. Inbox and Upcoming no longer hold the open task themselves.
    func testTheRowOfTheOpenTaskIsLitUntilItIsClosed() throws {
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Task 0" })).first)
        #if os(macOS)
        let pages = [SidebarItem.inbox, .today]
        #else
        let pages = [SidebarItem.inbox, .today, .upcoming]
        #endif
        for item in pages {
            let popouts = PopoutController()
            try show(NavigationStack { ListScreen(item: item) }.environment(popouts).modelContainer(container)) { root in
                @MainActor func lit() -> Int {
                    #if os(macOS)
                    Self.all(root).compactMap { $0 as? NSTableView }.map(\.numberOfSelectedRows).max() ?? 0
                    #else
                    Self.all(root).compactMap { ($0 as? UICollectionView)?.indexPathsForSelectedItems?.count }.max() ?? 0
                    #endif
                }
                XCTAssertEqual(lit(), 0, "\(item)")
                for turn in ["once", "and again"] {
                    popouts.selectedTask = task
                    spin()
                    XCTAssertEqual(lit(), 1, "\(item): lit while it is open, \(turn)")
                    popouts.selectedTask = nil
                    spin()
                    XCTAssertEqual(lit(), 0, "\(item): and no longer, \(turn)")
                }
            }
        }
    }
}
