import XCTest
import SwiftUI
import SwiftData
import OSLog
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
        for page in [InboxView(), UpcomingView(), FlipboardView(), TaskListView(selection: .today)] as [any View] {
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
        for item in [SidebarItem.inbox, .today, .completed, .project(group.id), .label(label.id), .upcoming] {
            show(NavigationStack { ListScreen(item: item) }.environment(PopoutController()).modelContainer(container))
        }
        let said = try OSLogStore(scope: .currentProcessIdentifier)
            .getEntries(at: OSLogStore(scope: .currentProcessIdentifier).position(date: began), matching: NSPredicate(format: "subsystem == %@", "com.apple.SwiftUI"))
            .map(\.composedMessage).filter { $0.contains("Unable to determine number of views per element") }
        XCTAssertTrue(said.contains { $0.contains("Array<Known>") }, "SwiftUI says which lists it can't count: \(said)")
        for line in said where line.contains("Array<TaskItem>") || line.contains("Array<ListRow<") { XCTFail(line) }
    }

    private func show(_ view: some View) {
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        spin()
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
        window.isHidden = true
        window.rootViewController = nil
        #endif
        spin()
    }

    private func spin() {
        let end = Date().addingTimeInterval(0.3)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// A list with none but your own tasks is given them as they are; with a shared one among them each row says which it is.
    func testAListWithNothingSharedIsATasksList() throws {
        let tasks = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)])).prefix(3)
        XCTAssertEqual(ListRowsForEach<EmptyView, EmptyView>.ownTasks(tasks.map { .own($0) })?.map(\.id), tasks.map(\.id), "in the order given")
        XCTAssertEqual(ListRowsForEach<EmptyView, EmptyView>.ownTasks([])?.count, 0)
    }
}
