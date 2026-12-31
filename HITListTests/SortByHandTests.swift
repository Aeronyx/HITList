import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Round 44, brief 230: the Inbox and a Group sorted by hand, by the number every task has always had and synced (`sortOrder`).
@MainActor
final class SortByHandTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var popouts: PopoutController!
    private static var kept: [ModelContainer] = []
    private let today = Calendar.current.startOfDay(for: Date())
    private var defaults: UserDefaults { AppGroup.defaults }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "SortByHandTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        forget()
    }

    override func tearDown() async throws {
        #if os(macOS)
        page?.close()
        page = nil
        #endif
        forget()
        popouts = nil
        Self.kept.append(container)
        container = nil
    }

    private func forget() {
        for key in [Preferences.inboxSort, Preferences.inboxSortBeforeHand, Preferences.groupsByHand] { defaults.removeObject(forKey: key) }
    }

    /// Tasks in the order they were made, the first of the highest priority: the Inbox's own order.
    @discardableResult
    private func add(_ titles: String..., group: Project? = nil, days: Int = 0) throws -> [TaskItem] {
        let count = try context.fetchCount(FetchDescriptor<TaskItem>())
        let tasks = titles.enumerated().map { index, title in
            let task = TaskItem(title: title, dueDate: Calendar.current.date(byAdding: .day, value: days, to: today), project: group)
            task.createdAt = Date(timeIntervalSinceReferenceDate: Double(count + index))
            context.insert(task)
            return task
        }
        try context.save()
        return tasks
    }

    // MARK: What is stored

    func testAGroupKeepsItsSortOnThisDevice() {
        let home = UUID(), work = UUID(), gone = UUID()
        var stored = Preferences.groupsByHand("", setting: gone, byHand: true, among: [home, work, gone])
        stored = Preferences.groupsByHand(stored, setting: home, byHand: true, among: [home, work, gone])
        XCTAssertTrue(Preferences.isByHand(home, in: stored))
        XCTAssertTrue(Preferences.isByHand(gone, in: stored))
        XCTAssertFalse(Preferences.isByHand(work, in: stored))
        stored = Preferences.groupsByHand(stored, setting: work, byHand: true, among: [home, work])
        XCTAssertFalse(Preferences.isByHand(gone, in: stored), "a Group that was deleted is forgotten")
        stored = Preferences.groupsByHand(stored, setting: home, byHand: false, among: [home, work])
        XCTAssertEqual([home, work].map { Preferences.isByHand($0, in: stored) }, [false, true])
        XCTAssertEqual(Preferences.sort("manual", offered: ListSort.today), .priority, "Today is never sorted by hand")
        XCTAssertEqual(Preferences.sortBeforeHand("group"), .group)
        XCTAssertEqual(Preferences.sortBeforeHand("manual"), .priority)
    }

    /// Only the tasks whose place changes are touched, in one save, and their place is in every backup and every record.
    func testAMoveTouchesOnlyWhatItWrites() throws {
        let tasks = try add("One", "Two", "Three", "Four")
        let before = tasks.map(\.updatedAt)
        final class Saves { var count = 0 }
        let saves = Saves()
        let watch = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in saves.count += 1 }
        defer { NotificationCenter.default.removeObserver(watch) }
        let hand = HandSort(rows: tasks.map { .own($0) }, popouts: popouts, context: context, reduceMotion: true)
        hand.move(tasks[2].id, to: 1)
        XCTAssertEqual(ManualOrder.ordered(tasks).map(\.title), ["One", "Three", "Two", "Four"])
        XCTAssertEqual(tasks.map { $0.sortOrder != 0 }, [true, false, true, false], "its own place and the one above it")
        XCTAssertEqual(zip(tasks, before).map { $0.updatedAt != $1 }, [false, false, true, false], "and only its own date")
        XCTAssertEqual(saves.count, 1)
        hand.move(tasks[0].id, to: 0)
        XCTAssertEqual(saves.count, 1, "a row put back writes nothing")
        XCTAssertNil(popouts.moveToast, "a row in a new place says it all")
    }

    /// VoiceOver's Move up and Move down; at either end there is nowhere to go.
    func testAStepUpAndDown() throws {
        let tasks = try add("One", "Two", "Three")
        func hand() -> HandSort { HandSort(rows: ManualOrder.ordered(tasks.map { TaskListRow.own($0) }), popouts: popouts, context: context, reduceMotion: true) }
        func order() -> [String] { ManualOrder.ordered(tasks).map(\.title) }
        hand().step(tasks[0].id, by: -1)
        hand().step(tasks[2].id, by: 1)
        XCTAssertEqual(order(), ["One", "Two", "Three"])
        XCTAssertEqual(tasks.map(\.sortOrder), [0, 0, 0])
        hand().step(tasks[1].id, by: -1)
        XCTAssertEqual(order(), ["Two", "One", "Three"])
        hand().step(tasks[1].id, by: 1)
        XCTAssertEqual(order(), ["One", "Two", "Three"])
        hand().step(tasks[0].id, by: 1)
        hand().step(tasks[0].id, by: 1)
        XCTAssertEqual(order(), ["Two", "Three", "One"])
    }

    /// A completed task shown by Show completed is given no place; a shared one can't have one, and says so.
    func testWhatIsGivenNoPlace() throws {
        let tasks = try add("One", "Done", "Three")
        TaskActions.toggleCompletion(tasks[1], in: context)
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let trip = try store.createList(title: "Trip"), tickets = try store.addTask(to: trip.id, title: "Tickets", due: nil)
        let rows = tasks.map { TaskListRow.own($0) } + [.shared(SharedRow(task: tickets, list: trip, people: []))]
        let hand = HandSort(rows: rows, popouts: popouts, context: context, reduceMotion: true)
        hand.move(tickets.id, to: 0)
        XCTAssertEqual(popouts.moveToast?.message, "Can’t move: shared tasks have no order by hand")
        XCTAssertEqual(tasks.map(\.sortOrder), [0, 0, 0])
        hand.move(tasks[0].id, to: 3)
        XCTAssertEqual(tasks.map { $0.sortOrder != 0 }, [true, false, true])
        XCTAssertLessThan(tasks[2].sortOrder, tasks[0].sortOrder)
    }

    /// A sub-task's place in its checklist is no place in a list, also when a repair makes a task of it.
    func testASubtasksNumberIsNoPlace() throws {
        let parent = try add("Parent")[0]
        for title in ["a", "b", "c"] { _ = try TaskActions.addSubtask(title, to: parent, in: context) }
        let last = try XCTUnwrap(parent.orderedSubtasks.last)
        XCTAssertEqual(last.sortOrder, 2)
        XCTAssertEqual(last.filterManualOrder, 0)
        // A loop, as two devices can make one: the repair sets a task free.
        parent.parent = last
        try context.save()
        XCTAssertGreaterThan(try Deduplicator.repairSubtasks(in: context), 0)
        for task in [parent, last] where task.parent == nil { XCTAssertEqual(task.sortOrder, 0, task.title) }
        XCTAssertTrue(parent.parent == nil || last.parent == nil)
    }

    #if os(macOS)
    // MARK: On the Mac, by a drag

    private var page: HostedMacPage!

    private func open(_ item: SidebarItem) {
        page?.close()
        page = HostedMacPage(NavigationStack { ListScreen(item: item) }.environment(popouts).modelContainer(container))
    }

    /// The titles as the list has them, read from what each row would drag.
    private func shown() throws -> [String] {
        try page.rows.indices.compactMap { row in
            guard page.dragged(row: row) != nil, let id = TaskDrag.current?.id else { return nil }
            return try XCTUnwrap(TaskActions.task(withID: id, in: context)).title
        }
    }

    /// Takes the row at `from` and lets it go `y` down in the row at `to`.
    private func drag(_ from: Int, to: Int, y: CGFloat) -> Bool {
        XCTAssertNotNil(page.dragged(row: from))
        return page.carry(over: [page.place(row: from, x: 200, y: 20), page.place(row: to, x: 200, y: y)]).taken
    }

    func testTheInboxSortedByHandTakesARowWhereItIsLetGo() throws {
        let tasks = try add("One", "Two", "Three", "Four")
        tasks[3].priority = 1
        try context.save()
        open(.inbox)
        let sorted = ["Four", "One", "Two", "Three"]
        XCTAssertEqual(try shown(), sorted)
        XCTAssertFalse(drag(0, to: 2, y: 4))
        XCTAssertEqual(popouts.moveToast?.action, "Sort by hand")
        popouts.undoMove(in: context)
        EventLoop.wait(0.3)
        XCTAssertEqual(defaults.string(forKey: Preferences.inboxSort), "manual", "the toast's tap")
        XCTAssertEqual(try shown(), sorted, "moves nothing")

        XCTAssertTrue(drag(3, to: 1, y: 2), "between two rows")
        XCTAssertEqual(try shown(), ["Four", "Three", "One", "Two"])
        XCTAssertNil(popouts.moveToast)
        let bottom = page.rect(3).height - 2
        XCTAssertTrue(drag(0, to: 3, y: bottom), "below the last")
        XCTAssertEqual(try shown(), ["Three", "One", "Two", "Four"])
        XCTAssertNotNil(page.dragged(row: 1))
        XCTAssertTrue(page.carry(over: [page.place(row: 1, x: 200, y: 20), NSPoint(x: 200, y: 40)]).taken, "in the empty room under the list")
        XCTAssertEqual(try shown(), ["Three", "Two", "Four", "One"])
        XCTAssertTrue(drag(3, to: 0, y: 1), "to the top")
        XCTAssertEqual(try shown(), ["One", "Three", "Two", "Four"])
        XCTAssertNotNil(page.dragged(row: 2))
        let top = page.place(row: 0, x: 200, y: 0)
        XCTAssertTrue(page.carry(over: [NSPoint(x: top.x, y: top.y + 4)]).taken, "in the strip above the first")
        XCTAssertEqual(try shown(), ["Two", "One", "Three", "Four"])
        XCTAssertFalse(drag(1, to: 0, y: bottom), "to where it is: it flies back")
        XCTAssertNil(popouts.moveToast)
        page.click(row: 2, x: 200)
        XCTAssertEqual(popouts.task?.title, "Three", "a click still opens the task")
        XCTAssertEqual(tasks.map(\.isCompleted), [false, false, false, false])
        XCTAssertEqual(Set(tasks.map(\.dueDate)), [today])
    }

    /// AppKit asks the row under a drag whether to scroll the list: near its ends it does, so a row gets to where the list goes on.
    func testAListThatGoesOnScrollsForADrag() throws {
        for n in 0..<30 { try add("Task \(n)") }
        defaults.set("manual", forKey: Preferences.inboxSort)
        open(.inbox)
        page.scroll(by: 300)
        XCTAssertNotNil(page.dragged(row: 6))
        XCTAssertEqual([4, 300, 590].map { page.scrollsForADrag(at: NSPoint(x: 200, y: $0)) }, [true, false, true])
    }

    /// Whatever the Inbox was sorted by, By hand begins with that very order, without its headers.
    func testByHandBeginsWithTheOrderOnTheScreen() throws {
        let work = Project(name: "Work", sortOrder: 0), home = Project(name: "Home", sortOrder: 1)
        context.insert(work)
        context.insert(home)
        try add("Later", group: home, days: 5)[0].priority = 1
        try add("Now", group: home)
        try add("Loose", days: 2)
        try add("Desk", group: work, days: 9)
        for sort in [ListSort.priority, .group, .date] {
            forget()
            defaults.set(sort.rawValue, forKey: Preferences.inboxSort)
            open(.inbox)
            let before = try shown()
            XCTAssertEqual(before.count, 4)
            XCTAssertFalse(drag(0, to: 2, y: 30), "\(sort)")
            XCTAssertEqual(popouts.moveToast?.message, "Can’t move: this list is sorted by \(sort.inWords)")
            popouts.undoMove(in: context)
            EventLoop.wait(0.3)
            XCTAssertEqual(try shown(), before, "\(sort)")
        }
    }

    /// A Group's own list is sorted by hand by itself, and Today never is.
    func testAGroupsOwnListIsSortedByHandAlone() throws {
        let home = Project(name: "Home"), work = Project(name: "Work")
        context.insert(home)
        context.insert(work)
        try add("Tomorrow", group: home, days: 1)
        try add("Today", "Today too", group: home)
        try add("Desk", "Chair", group: work)
        open(.project(home.id))
        let sorted = ["Today", "Today too", "Tomorrow"]
        XCTAssertEqual(try shown(), sorted)
        XCTAssertFalse(drag(2, to: 0, y: 4))
        XCTAssertEqual(popouts.moveToast?.message, "Can’t move: this list is sorted by date")
        XCTAssertEqual(popouts.moveToast?.action, "Sort by hand")
        popouts.undoMove(in: context)
        EventLoop.wait(0.3)
        XCTAssertEqual(try shown(), sorted, "moves nothing")
        XCTAssertTrue(drag(2, to: 0, y: 2))
        XCTAssertEqual(try shown(), ["Tomorrow", "Today", "Today too"])
        open(.project(work.id))
        XCTAssertFalse(drag(1, to: 0, y: 4))
        XCTAssertEqual(popouts.moveToast?.isRefusal, true, "Work is by date still")
        open(.today)
        XCTAssertFalse(drag(3, to: 0, y: 4))
        XCTAssertEqual(popouts.moveToast?.action, "OK", "Today can't be")
        open(.project(home.id))
        XCTAssertEqual(try shown(), ["Tomorrow", "Today", "Today too"], "Home is as it was left")
    }

    /// Sorted by hand SwiftUI still counts the rows, and the mouse draws none again.
    func testTheMouseDrawsNoRowAgainByHand() throws {
        try XCTSkipUnless(MadeUpMouse.isFelt, "this macOS gives SwiftUI no hover for a made-up event")
        try add("One", "Two", "Three", "Four")
        defaults.set("manual", forKey: Preferences.inboxSort)
        open(.inbox)
        // A row is live once the mouse has come to it, and is from then on.
        XCTAssertEqual(page.rows.count, 4)
        let before = TaskRowToolChoice.asked
        for row in 0..<4 { page.hover(row: row) }
        XCTAssertEqual(TaskRowToolChoice.asked, before)
    }

    /// A switch has a place among the rows, and goes nowhere else.
    func testASwitchCanBePlacedAndNothingMore() throws {
        let flips = try Flipboard.createSwitch(title: "Floss", rule: .daily, in: context), home = Project(name: "Home")
        XCTAssertFalse(TaskRowToolChoice(flips).handle)
        XCTAssertTrue(TaskRowToolChoice(flips, byHand: true).handle)
        XCTAssertTrue(TaskDrag.canDrag(flips, byHand: true))
        for place in [TaskDropPlace.inbox, .today, .group(home.id)] { XCTAssertFalse(place.takes(.init(flips)), "\(place)") }
    }
    #endif
}
