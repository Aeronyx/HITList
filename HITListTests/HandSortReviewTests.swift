import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Round 45, brief 247b: what sorting by hand lost or changed that nobody had asked it to, on one device and between two.
@MainActor
final class HandSortReviewTests: XCTestCase {
    private typealias Device = SyncEngineTwoDeviceTests.Device
    private var devices: [Device] = []
    private static var kept: [ModelContainer] = []
    private let today = Calendar.current.startOfDay(for: Date())

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
    }

    // MARK: The store and its lists

    private func store() -> ModelContext {
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        return container.mainContext
    }

    private func popouts() -> PopoutController {
        PopoutController(draftDefaults: UserDefaults(suiteName: "HandSortReviewTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
    }

    /// Tasks due today, in the order they are named.
    @discardableResult
    private func add(_ titles: [String], group: Project? = nil, in context: ModelContext) throws -> [TaskItem] {
        let count = try context.fetchCount(FetchDescriptor<TaskItem>())
        let tasks = titles.enumerated().map { index, title in
            let task = TaskItem(title: title, dueDate: today, project: group)
            task.createdAt = Date(timeIntervalSinceReferenceDate: Double(count + index))
            task.updatedAt = task.createdAt
            context.insert(task)
            return task
        }
        try context.save()
        return tasks
    }

    private func task(_ title: String, _ context: ModelContext) throws -> TaskItem {
        try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })).first, title)
    }

    /// The Inbox sorted by hand, as `InboxView` has it.
    private func inbox(_ context: ModelContext, completed: Bool = false) throws -> [TaskListRow] {
        ManualOrder.ordered(TaskOrdering.inbox(try context.fetch(FetchDescriptor<TaskItem>()), includeCompleted: completed).map { TaskListRow.own($0) })
    }

    /// A Group's own list sorted by hand, as `TaskListView` has it.
    private func list(_ group: Project, _ context: ModelContext) throws -> [TaskListRow] {
        let tasks = try context.fetch(FetchDescriptor<TaskItem>()).filter { $0.project?.id == group.id && $0.parent == nil && !$0.isCompleted }
        return ManualOrder.ordered(TaskListView.daySections(FilterQuery.defaultSort(tasks.map { TaskListRow.own($0) }), now: Date()).flatMap(\.rows))
    }

    private func titles(_ rows: [TaskListRow]) -> [String] { rows.map(\.filterTitle) }

    private func hand(_ rows: [TaskListRow], _ context: ModelContext) -> HandSort {
        HandSort(rows: rows, popouts: popouts(), context: context, reduceMotion: true)
    }

    /// Drags a row to just above another in the same list.
    private func drag(_ title: String, above other: String, in rows: [TaskListRow], _ context: ModelContext) throws {
        let offset = try XCTUnwrap(rows.firstIndex { $0.filterTitle == other })
        hand(rows, context).move(try task(title, context).id, to: offset)
    }

    // MARK: Two devices

    private func device(_ name: String, _ cloud: FakeCloud) async -> Device {
        let device = Device(name, cloud: cloud)
        devices.append(device)
        await device.start()
        return device
    }

    /// A Mac and an iPhone with the same tasks.
    private func two(_ titles: [String]) async throws -> (mac: Device, phone: Device) {
        let cloud = FakeCloud()
        let mac = await device("Mac", cloud), phone = await device("iPhone", cloud)
        try add(titles, in: mac.context)
        try await mac.sync()
        try await phone.sync()
        XCTAssertEqual(try self.titles(inbox(phone.context)), titles)
        return (mac, phone)
    }

    /// Both, until neither has anything to say.
    private func meet(_ mac: Device, _ phone: Device) async throws {
        for _ in 0..<3 {
            try await mac.sync()
            try await phone.sync()
        }
    }

    /// A moment that the devices' clocks can tell from the one before.
    private func later() async throws { try await Task.sleep(for: .milliseconds(20)) }

    // MARK: Where a row is let go

    #if os(macOS)
    /// The six dots stand at a row's very edge: a hand that drifted a few points to the left on its way let go beside the rows, and the
    /// row went to the end of the list, with a number for every task above it. In a window like the app's: under a toolbar, beside the
    /// sidebar.
    func testARowLetGoBesideTheRowsLandsAtThatHeight() throws {
        let context = store(), names = (1...30).map { "Task \($0)" }, tasks = try add(names, in: context)
        AppGroup.defaults.set("manual", forKey: Preferences.inboxSort)
        defer { AppGroup.defaults.removeObject(forKey: Preferences.inboxSort) }
        // The Inbox opens at its top, not where another test left it.
        PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "HandSortReviewTests")!, forgets: true)
        let page = HostedMacPage(NavigationSplitView { Color.clear } detail: { ListScreen(item: .inbox) }.environment(popouts()).modelContainer(context.container),
                                 size: NSSize(width: 900, height: 600), whole: true)
        defer { page.close() }
        func title(_ row: Int) throws -> String {
            XCTAssertNotNil(page.dragged(row: row))
            return try XCTUnwrap(TaskDrag.current.flatMap { TaskActions.task(withID: $0.id, in: context) }).title
        }
        func place(_ row: Int) -> NSRect { page.rowView(row).convert(page.rowView(row).bounds, to: nil) }
        /// Takes a row, from an order nobody has touched, and lets it go beside another, near its top: it has to stand right above it.
        func letGo(_ row: Int, beside other: Int, atItsEnd: Bool = false, over: () -> Void = {}) throws {
            for task in tasks { task.sortOrder = 0 }
            try context.save()
            EventLoop.wait(0.4)
            let next = try title(other), moved = try title(row), beside = place(other)
            let point = NSPoint(x: atItsEnd ? beside.maxX - 6 : beside.minX + 6, y: beside.maxY - 4)
            XCTAssertTrue(page.carry(over: [page.place(row: row, x: 40, y: 20), point]) { if $0 == 1 { over() } }.taken)
            var expected = names.filter { $0 != moved }
            expected.insert(moved, at: try XCTUnwrap(expected.firstIndex(of: next)))
            XCTAssertEqual(try titles(inbox(context)), expected, "\(moved) beside \(next), at its end: \(atItsEnd)")
        }
        let rest = page.picture().tiffRepresentation
        for atItsEnd in [false, true] {
            try letGo(1, beside: 3, atItsEnd: atItsEnd) { XCTAssertNotEqual(page.picture().tiffRepresentation, rest, "a line says where") }
            XCTAssertEqual(tasks.count { $0.sortOrder != 0 }, 3)
        }
        // In a list that is scrolled, beside the row at its top: it went to the top of the whole list.
        page.scroll(by: 300)
        let list = page.table.enclosingScrollView!, top = list.convert(list.bounds, to: nil).maxY - list.contentInsets.top
        let topmost = try XCTUnwrap(page.rows.indices.first { place($0).maxY <= top })
        try letGo(topmost + 3, beside: topmost)
    }
    #endif

    // MARK: What a drag says of the tasks it passes

    /// A task is deleted on the phone, which is away; on the Mac another is dragged past the place where it still stands. It was back on
    /// both: the drag had dated every task above the row it moved, and a change after a deletion wins.
    func testADragDoesNotBringBackWhatWasDeletedOnTheOtherDevice() async throws {
        for macIsFirst in [true, false] {
            let (mac, phone) = try await two(["One", "Two", "Three", "Four", "Five"])
            TaskActions.delete(try task("Two", phone.context), in: phone.context)
            await phone.engine.settle()
            try await later()
            try drag("Five", above: "Four", in: inbox(mac.context), mac.context)
            if macIsFirst { try await meet(mac, phone) } else { try await meet(phone, mac) }
            for device in [mac, phone] {
                XCTAssertEqual(try titles(inbox(device.context)), ["One", "Three", "Five", "Four"], "\(device.name), the Mac first: \(macIsFirst)")
            }
        }
    }

    /// What Claude asked for while no device was there is not done to a task that the person has changed since, and Undo last import says
    /// how many of its tasks they have changed. A drag changes the one that is dragged.
    func testADragIsAChangeOfTheOneTaskThatIsDragged() throws {
        let w = ClaudeToolsWorld()
        let tasks = try ["One", "Two", "Three", "Four"].map { try w.insert($0, due: w.day(0)) }
        w.cameAt = w.day(0, hour: 15)
        try drag("Four", above: "Three", in: inbox(w.context), w.context)
        XCTAssertEqual(try titles(inbox(w.context)), ["One", "Two", "Four", "Three"])
        let answer = w.call(ClaudeTools.completeTasks, on: tasks[0], tasks[3])
        XCTAssertEqual(tasks.map(\.isCompleted), [true, false, false, false], answer.text)
        let context = store(), imported = try add(["One", "Two", "Three", "Four"], in: context)
        let receipt = TodoistImporter.Receipt(date: Date(timeIntervalSinceReferenceDate: 60), taskIDs: imported.map(\.id), checklistIDs: [], groupIDs: [], labelIDs: [])
        try drag("Four", above: "Three", in: inbox(context), context)
        XCTAssertEqual(try TodoistImporter.changedSince(receipt, in: context).changed, 1)
    }
}
