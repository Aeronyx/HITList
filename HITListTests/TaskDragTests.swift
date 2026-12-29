import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

#if os(macOS)
import AppKit

/// Round 44, brief 230: a row dragged to the sidebar moves its task there, and one let go in a sorted list flies back with a word. The
/// drags are made up (`HostedMacPage.carry`): what a list would begin, and what AppKit tells the view a drag is over.
@MainActor
final class TaskDragTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var popouts: PopoutController!
    private var page: HostedMacPage!
    private static var kept: [ModelContainer] = []
    private let today = Calendar.current.startOfDay(for: Date())
    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        popouts = controller()
    }

    override func tearDown() async throws {
        page?.close()
        page = nil
        popouts = nil
        Self.kept.append(container)
        container = nil
    }

    private func controller(_ rows: SharedRows? = nil) -> PopoutController {
        PopoutController(draftDefaults: UserDefaults(suiteName: "TaskDragTests")!, center: NotificationCenter(),
                         sharedRows: rows ?? SharedRows(store: { nil }))
    }

    private func task(_ title: String, due: Date? = nil, group: Project? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, dueDate: due, project: group)
        context.insert(task)
        try context.save()
        return task
    }

    private func group(_ name: String, order: Int = 0) throws -> Project {
        let group = Project(name: name, sortOrder: order)
        context.insert(group)
        try context.save()
        return group
    }

    private func open(_ item: SidebarItem) {
        page?.close()
        page = HostedMacPage(NavigationStack { ListScreen(item: item) }.environment(popouts).modelContainer(container))
    }

    // MARK: What can be dragged

    func testAListBeginsADragOfAnOpenTasksRowAndOfNoOther() throws {
        let open = try task("Open", due: today), done = try task("Done", due: today)
        open.createdAt = .distantPast
        TaskActions.toggleCompletion(done, in: context)
        self.open(.inbox)
        XCTAssertEqual(page.rows.count, 1)
        let item = try XCTUnwrap(page.dragged(row: 0), "the list begins a drag of it")
        XCTAssertEqual(TaskDrag.current?.id, open.id)
        XCTAssertFalse(item.types.contains(.string), "nothing that a text field would take")
        XCTAssertFalse(TaskDrag.canDrag(done))
        let floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, in: context)
        XCTAssertFalse(TaskDrag.canDrag(floss), "a switch moves when it is flipped")
    }

    // MARK: The sidebar

    /// Carries the drag down the sidebar and says where it would be taken: the middles of the rows, 32 pt each.
    private func takers(x: CGFloat = 120) -> [NSPoint] {
        let height = page.root.bounds.height
        let points = stride(from: 4, to: height - 60, by: 8).map { NSPoint(x: x, y: height - $0) }
        let operations = page.carry(over: points, letsGo: false, pause: 0.01).operations
        var middles: [NSPoint] = [], run: [NSPoint] = []
        for (point, operation) in zip(points + [.zero], operations + [[]]) {
            if operation == .move { run.append(point); continue }
            for start in stride(from: 0, to: run.count, by: 4) where run.count - start >= 4 { middles.append(NSPoint(x: x, y: (run[start].y + run[start + 3].y) / 2)) }
            run = []
        }
        return middles
    }

    private func openSidebar() {
        page?.close()
        page = HostedMacPage(SidebarView(selection: .constant(.today)).environment(popouts).modelContainer(container), size: NSSize(width: 240, height: 700))
    }

    func testTheSidebarTakesATaskWhereItWouldChangeSomething() throws {
        let home = try group("Home"), errands = try group("Errands", order: 1)
        let moving = try task("Buy stamps", due: day(1), group: home)
        _ = try TaskActions.addSubtask("Count them", to: moving, in: context)
        moving.recurrenceRule = .weekly
        moving.labels = [try TaskActions.findOrCreateLabel(named: "errands", in: context)]
        try context.save()
        openSidebar()
        _ = TaskDrag.begin(.init(moving))
        let places = takers()
        XCTAssertEqual(places.count, 3, "Inbox, Today and Errands: not its own Group, nor Upcoming, Completed, Shared Tasks: \(places)")
        guard places.count == 3 else { return }
        let rest = page.picture()
        page.carry(over: [places[2]], letsGo: false) { _ in XCTAssertNotEqual(self.page.picture().tiffRepresentation, rest.tiffRepresentation, "it lights") }
        XCTAssertTrue(page.carry(over: [places[2]]).taken)
        XCTAssertEqual(moving.project?.id, errands.id)
        XCTAssertEqual(moving.subtasks?.first?.project?.id, errands.id, "its checklist with it")
        XCTAssertEqual(moving.dueDate, day(1))
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Errands")
        popouts.undoMove(in: context)
        XCTAssertEqual(moving.project?.id, home.id)
        XCTAssertEqual(moving.subtasks?.first?.project?.id, home.id)

        _ = TaskDrag.begin(.init(moving))
        XCTAssertTrue(page.carry(over: [places[1]]).taken)
        XCTAssertEqual(moving.dueDate.map(Calendar.current.startOfDay), today)
        XCTAssertEqual(moving.project?.id, home.id, "Today is a day, not a Group")
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Today")
        popouts.undoMove(in: context)
        XCTAssertEqual(moving.dueDate, day(1))

        _ = TaskDrag.begin(.init(moving))
        XCTAssertTrue(page.carry(over: [places[0]]).taken)
        XCTAssertNil(moving.project)
        XCTAssertEqual(moving.dueDate, day(1), "out of its Group, its date kept")
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Inbox")
        XCTAssertFalse(context.hasChanges, "saved")
        XCTAssertEqual([moving.recurrence, moving.labelList.first?.name], [RecurrenceRule.weekly.encoded, "errands"], "a drop drops nothing")
        XCTAssertFalse(moving.isCompleted)
    }

    /// A drag of a Group that was let go nowhere is not remembered when a task comes: no Group changes place.
    func testATaskNeverReordersTheGroups() throws {
        let home = try group("Home"), errands = try group("Errands", order: 1)
        let moving = try task("Buy stamps", due: today, group: home)
        openSidebar()
        _ = TaskDrag.begin(.init(moving))
        let places = takers()
        XCTAssertEqual(places.count, 2, "Inbox and Errands: \(places)")
        guard places.count == 2 else { return }
        // A Group's own drag is text, and text alone is no task.
        XCTAssertFalse(page.carry(over: [places[0]], types: [.string]).taken)
        XCTAssertNotNil(moving.project)
        page.carry(over: [places[1]])
        XCTAssertEqual([home.sortOrder, errands.sortOrder], [0, 1])
        XCTAssertEqual(moving.project?.id, errands.id)
    }

    func testUndoOfAGroupMoveLeavesALaterOneAlone() throws {
        let home = try group("Home"), errands = try group("Errands", order: 1), work = try group("Work", order: 2)
        let moving = try task("Buy stamps", group: home)
        XCTAssertNil(TaskActions.move(moving, toGroup: home, in: context), "there already")
        let move = try XCTUnwrap(TaskActions.move(moving, toGroup: errands, in: context))
        TaskActions.setProject(work, of: moving, in: context)
        XCTAssertFalse(TaskActions.undo(move, in: context))
        XCTAssertEqual(moving.project?.id, work.id)
        TaskActions.setProject(errands, of: moving, in: context)
        context.delete(home)
        try context.save()
        XCTAssertFalse(TaskActions.undo(move, in: context), "the Group it came from has gone")
        XCTAssertEqual(moving.project?.id, errands.id)
    }

    /// A shared task has a day and no Group of yours; one you may only look at has not even that.
    func testASharedTaskGoesToTodayAlone() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let trip = try store.createList(title: "Trip")
        let tickets = try store.addTask(to: trip.id, title: "Tickets", due: SharedDue(date: day(2), hasTime: false))
        let rows = SharedRows(store: { store })
        popouts = controller(rows)
        let row = try XCTUnwrap(rows.row(tickets.id)), dragged = TaskDrag.Dragged(row), somewhere = try group("Home")
        XCTAssertTrue(TaskDrag.canDrag(row))
        XCTAssertFalse(TaskDropPlace.inbox.takes(dragged))
        XCTAssertFalse(TaskDropPlace.group(somewhere.id).takes(dragged))
        XCTAssertTrue(TaskDropPlace.today.takes(dragged))
        XCTAssertTrue(TaskDropPlace.today.take(dragged, popouts: popouts, in: context))
        XCTAssertEqual(rows.row(tickets.id)?.task.due.value.map { Calendar.current.startOfDay(for: $0.date) }, today)
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Today")
        XCTAssertFalse(TaskDropPlace.today.takes(.init(try XCTUnwrap(rows.row(tickets.id)))), "there already")
        var looked = dragged
        looked.isReadOnly = true
        XCTAssertFalse(TaskDropPlace.today.takes(looked))
    }

    /// A task that was completed or deleted while it was in the air is left alone.
    func testATaskThatWentMeanwhileIsNotMoved() throws {
        let home = try group("Home")
        let done = try task("Done meanwhile", due: day(1)), gone = try task("Gone", due: day(1))
        let dragged = TaskDrag.Dragged(done), deleted = TaskDrag.Dragged(gone)
        TaskActions.toggleCompletion(done, in: context)
        TaskActions.delete(gone, in: context)
        for place in [TaskDropPlace.today, .group(home.id)] {
            XCTAssertFalse(place.take(dragged, popouts: popouts, in: context))
            XCTAssertFalse(place.take(deleted, popouts: popouts, in: context))
        }
        XCTAssertNil(done.project)
        XCTAssertNil(popouts.moveToast)
    }

    // MARK: A sorted list

    func testARowLetGoInASortedListFliesBackWithAWord() throws {
        let home = try group("Home")
        for n in 0..<4 { _ = try task("Task \(n)", due: today, group: home) }
        let lists: [(SidebarItem, String)] = [(.inbox, "priority"), (.today, "priority"), (.project(home.id), "date")]
        for (item, order) in lists {
            open(item)
            XCTAssertNotNil(page.dragged(row: 0), "\(item)")
            let from = page.place(row: 0, x: 200, y: 20), to = page.place(row: 2, x: 200, y: 20)
            let dates = try context.fetch(FetchDescriptor<TaskItem>()).map(\.updatedAt)
            let drop = page.carry(over: [from, to])
            XCTAssertEqual(drop.operations, [.move, .move], "\(item): the list hears of the drop")
            XCTAssertFalse(drop.taken, "\(item): and does not take it, so the row flies back")
            XCTAssertEqual(popouts.moveToast?.message, "Can’t move: this list is sorted by \(order)")
            XCTAssertEqual(popouts.moveToast?.isRefusal, true)
            XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.updatedAt), dates, "nothing was written")
            popouts.dismissSoloToast()
        }
    }

    /// A click with a tremble in it, or a row put back in its place, asked for no move.
    func testARowPutBackSaysNothing() throws {
        for n in 0..<4 { _ = try task("Task \(n)", due: today) }
        open(.inbox)
        XCTAssertNotNil(page.dragged(row: 1))
        let from = page.place(row: 1, x: 200, y: 20)
        page.carry(over: [from, NSPoint(x: from.x + 30, y: from.y - 6)])
        XCTAssertNil(popouts.moveToast)
        XCTAssertNotNil(page.dragged(row: 1))
        page.carry(over: [from, page.place(row: 3, x: 200, y: 20), NSPoint(x: from.x, y: from.y + 4)])
        XCTAssertNil(popouts.moveToast, "there and back again")
    }

    /// One toast at a time, the refusal's among them; a tap or a swipe closes it and changes nothing.
    func testTheRefusalIsAToastLikeTheOthers() throws {
        let moving = try task("Buy stamps", due: today)
        popouts.showSortRefusal(.priority)
        XCTAssertEqual(popouts.moveToast?.action, "OK")
        popouts.undoMove(in: context)
        XCTAssertNil(popouts.moveToast)
        XCTAssertEqual(moving.dueDate, today)
        _ = popouts.move(moving, to: day(1), in: context)
        popouts.showSortRefusal(.group)
        XCTAssertEqual(popouts.moveToast?.message, "Can’t move: this list is sorted by Group", "in the move's place")
        popouts.undoMove(in: context)
        XCTAssertEqual(moving.dueDate, day(1), "and it undoes nothing")
    }

    // MARK: Upcoming

    /// A day lights only for a task that would change its day, and still takes one of a list you may only look at, to say so.
    func testADaysTargetIsToldWhatWouldChange() throws {
        let tomorrow = try task("Tomorrow's", due: Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: day(1)))
        XCTAssertFalse(TaskDrag.Dragged(tomorrow).changes(to: day(1)))
        XCTAssertTrue(TaskDrag.Dragged(tomorrow).changes(to: day(2)))
        XCTAssertTrue(TaskDrag.Dragged(try task("Undated")).changes(to: day(2)))
        let floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, in: context)
        XCTAssertFalse(TaskDrag.Dragged(floss).changes(to: day(2)))
    }

    func testTheBoardsDaysTakeACard() throws {
        let card = try task("Call the plumber", due: today)
        page = HostedMacPage(NavigationStack { ListScreen(item: .upcoming) }.environment(popouts).modelContainer(container), size: NSSize(width: 1200, height: 600))
        _ = TaskDrag.begin(.init(card))
        let points = stride(from: 20, to: 860, by: 20).map { NSPoint(x: CGFloat($0), y: 200) }
        let operations = page.carry(over: points, letsGo: false, pause: 0.01).operations
        let takes = zip(points, operations).filter { $0.1 == .move }.map(\.0.x)
        XCTAssertGreaterThan(try XCTUnwrap(takes.first), 280, "not today's column, where it is: \(takes)")
        let second = NSPoint(x: try XCTUnwrap(takes.first) + 60, y: 200)
        XCTAssertTrue(page.carry(over: [second]).taken)
        XCTAssertEqual(card.dueDate.map(Calendar.current.startOfDay), day(1))
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Tomorrow")
    }
}
#endif
