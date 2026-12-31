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

    // MARK: Two lists of one person

    /// The Inbox and a Group can each be in an order of one's own, and a task has one number for both. The first drag in a Group put its
    /// tasks in among those on top of the Inbox, and one to the Group's top went over the Inbox's first.
    func testADragInAGroupLeavesTheInboxInItsOrder() throws {
        let context = store(), work = Project(name: "Work")
        context.insert(work)
        try add(["W1", "W2", "W3", "W4"], group: work, in: context)
        try add(["A", "B", "C"], in: context)
        for title in ["A", "B", "C"] { try drag(title, above: try titles(inbox(context))[0], in: inbox(context), context) }
        XCTAssertEqual(try titles(inbox(context)), ["C", "B", "A", "W1", "W2", "W3", "W4"])
        try drag("W3", above: "W2", in: list(work, context), context)
        XCTAssertEqual(try titles(list(work, context)), ["W1", "W3", "W2", "W4"])
        XCTAssertEqual(try titles(inbox(context)), ["C", "B", "A", "W1", "W3", "W2", "W4"])
        try drag("W4", above: "W1", in: list(work, context), context)
        XCTAssertEqual(try titles(list(work, context)), ["W4", "W1", "W3", "W2"])
        XCTAssertEqual(try titles(inbox(context)), ["C", "B", "A", "W4", "W1", "W3", "W2"])
    }

    /// And the other way: a Group's undated tasks are in no Inbox, and a drag there does not know them.
    func testADragInTheInboxLeavesAGroupInItsOrder() throws {
        let context = store(), work = Project(name: "Work")
        context.insert(work)
        try add(["W1", "W2", "W3"], group: work, in: context)
        for note in try add(["Note", "Other note"], group: work, in: context) { note.dueDate = nil }
        try context.save()
        try drag("Note", above: "W1", in: list(work, context), context)
        try drag("Other note", above: "W1", in: list(work, context), context)
        XCTAssertEqual(try titles(list(work, context)), ["Note", "Other note", "W1", "W2", "W3"])
        try drag("W3", above: "W2", in: inbox(context), context)
        XCTAssertEqual(try titles(inbox(context)), ["W1", "W3", "W2"])
        XCTAssertEqual(try titles(list(work, context)), ["Note", "Other note", "W1", "W3", "W2"])
    }

    /// Drags of all kinds in the Inbox and two Groups: each lands where it is let go, and in the other lists no row but it, and those
    /// that got their first place with it, stands otherwise than before.
    func testNoDragChangesTheOrderOfAnotherList() throws {
        var random = SimRandom(seed: 247)
        for _ in 0..<TestDepth.of(1, whole: 4) {
            let context = store(), work = Project(name: "Work"), home = Project(name: "Home")
            context.insert(work)
            context.insert(home)
            try add((0..<8).map { "I\($0)" }, in: context)
            try add((0..<8).map { "W\($0)" }, group: work, in: context)
            try add((0..<8).map { "H\($0)" }, group: home, in: context)
            for note in try add(["Note", "Other note"], group: work, in: context) { note.dueDate = nil }
            for done in try add(["Done", "Done too"], group: home, in: context) { TaskActions.toggleCompletion(done, in: context) }
            func lists() throws -> [[TaskListRow]] { [try inbox(context), try list(work, context), try list(home, context)] }
            func unplaced() throws -> Set<String> { Set(try context.fetch(FetchDescriptor<TaskItem>()).filter { $0.sortOrder == 0 }.map(\.title)) }
            for turn in 0..<TestDepth.of(60, whole: 150) {
                let before = try lists(), first = try unplaced(), here = random.below(3), rows = before[here]
                let from = random.below(rows.count), to = turn % 3 == 0 ? 1 : random.below(rows.count + 1), moved = rows[from].filterTitle
                hand(rows, context).move(rows[from].id, to: to)
                let after = try lists(), others = first.subtracting(try unplaced()).union([moved])
                var expected = titles(rows)
                expected.insert(expected.remove(at: from), at: to > from ? to - 1 : to)
                XCTAssertEqual(titles(after[here]), expected, "turn \(turn)")
                for list in 0..<3 where list != here {
                    XCTAssertEqual(titles(after[list]).filter { !others.contains($0) }, titles(before[list]).filter { !others.contains($0) }, "turn \(turn), list \(list)")
                }
            }
        }
    }

    // MARK: Two devices at once

    /// Each moves a row before it hears of the other's: both stand where they were put.
    func testTwoDevicesThatSortAtOnceKeepBothMoves() async throws {
        let names = (0..<10).map { "Task \($0)" }
        // The phone's row goes above one that the Mac's passed, which got the very number the phone gave its own.
        var (mac, phone) = try await two(names)
        try drag("Task 5", above: "Task 2", in: inbox(mac.context), mac.context)
        try await later()
        try drag("Task 7", above: "Task 1", in: inbox(phone.context), phone.context)
        try await meet(mac, phone)
        for device in [mac, phone] { XCTAssertEqual(try titles(inbox(device.context)), [0, 7, 1, 5, 2, 3, 4, 6, 8, 9].map { names[$0] }, device.name) }
        // The phone's row passes the place where the Mac's still stands there: the phone's word on it, though later, was no move.
        (mac, phone) = try await two(names)
        try drag("Task 1", above: "Task 5", in: inbox(mac.context), mac.context)
        try await later()
        try drag("Task 6", above: "Task 3", in: inbox(phone.context), phone.context)
        try await meet(mac, phone)
        for device in [mac, phone] { XCTAssertEqual(try titles(inbox(device.context)), [0, 2, 6, 3, 4, 1, 5, 7, 8, 9].map { names[$0] }, device.name) }
    }

    // MARK: VoiceOver

    /// A completed task on show, and a shared one, have no place among the others: Move down stopped above it for good.
    func testMoveDownGoesPastARowThatHasNoPlace() throws {
        let context = store(), tasks = try add(["One", "Done", "Three", "Four"], in: context)
        TaskActions.toggleCompletion(tasks[1], in: context)
        func step(_ by: Int) throws -> [String] {
            hand(try inbox(context, completed: true), context).step(tasks[0].id, by: by)
            return try titles(inbox(context))
        }
        XCTAssertEqual(try step(1), ["Three", "One", "Four"])
        XCTAssertEqual(try step(1), ["Three", "Four", "One"])
        XCTAssertEqual(try step(1), ["Three", "Four", "One"], "the last")
        XCTAssertEqual(try step(-1), ["Three", "One", "Four"])
        XCTAssertEqual(try step(-1), ["One", "Three", "Four"])
        XCTAssertEqual(try step(-1), ["One", "Three", "Four"], "the first")
        XCTAssertEqual(tasks[1].sortOrder, 0)
    }

    // MARK: A checklist's lines

    /// A task is deleted on the phone while a line of its checklist is changed on the Mac: the line stays, as a task. Its place in the
    /// checklist was read as one in the list, above all that had been put in order.
    func testALineThatOutlivesItsTaskHasNoPlace() async throws {
        let (mac, phone) = try await two(["One", "Two", "Three"])
        for title in ["a", "b", "c"] { _ = try TaskActions.addSubtask(title, to: try task("One", mac.context), in: mac.context) }
        try drag("Three", above: "Two", in: inbox(mac.context), mac.context)
        try await meet(mac, phone)
        TaskActions.delete(try task("One", phone.context), in: phone.context)
        await phone.engine.settle()
        try await later()
        let line = try task("c", mac.context)
        line.title = "c, longer"
        line.touch()
        try mac.save()
        try await meet(phone, mac)
        for device in [mac, phone] { XCTAssertEqual(try titles(inbox(device.context)), ["Three", "Two", "c, longer"], device.name) }
        // Nor is it given a number so small that it would be taken for a checklist's.
        try drag("c, longer", above: "Three", in: inbox(mac.context), mac.context)
        try drag("Two", above: "c, longer", in: inbox(mac.context), mac.context)
        XCTAssertEqual(try titles(inbox(mac.context)), ["Two", "c, longer", "Three"])
    }

    // MARK: Lines, Groups and boards

    /// A checklist's lines, the Groups, the saved filters and the Switchboards are numbered from the first to the last: what the phone had deleted came back
    /// when another was dragged past it on the Mac.
    func testWhatIsDeletedStaysDeletedWhenAnotherIsDraggedPastIt() async throws {
        let (mac, phone) = try await two(["One"])
        for title in ["a", "b", "c"] { _ = try TaskActions.addSubtask(title, to: try task("One", mac.context), in: mac.context) }
        for (index, name) in ["Home", "Old", "Work"].enumerated() { mac.context.insert(Project(name: name, sortOrder: index)) }
        for device in [mac, phone] { try device.context.fetch(FetchDescriptor<SavedFilter>()).forEach(device.context.delete) }
        for (index, name) in ["Calls", "Later", "Soon"].enumerated() { mac.context.insert(SavedFilter(name: name, query: "today", sortOrder: index)) }
        for name in ["Morning", "Noon", "Evening"] { _ = try Flipboard.createSwitchboard(name: name, in: mac.context) }
        try mac.save()
        try await meet(mac, phone)
        func groups(_ device: Device) throws -> [Project] { try device.context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.sortOrder)])) }
        func filters(_ device: Device) throws -> [SavedFilter] { try device.context.fetch(FetchDescriptor<SavedFilter>(sortBy: [SortDescriptor(\.sortOrder)])) }
        func boards(_ device: Device) throws -> [Switchboard] { try Flipboard.switchboards(in: device.context) }
        TaskActions.delete(try task("b", phone.context), in: phone.context)
        phone.context.delete(try groups(phone)[1])
        phone.context.delete(try filters(phone)[1])
        try phone.save()
        Flipboard.deleteSwitchboard(try boards(phone)[1], deletingSwitches: false, in: phone.context)
        await phone.engine.settle()
        try await later()
        TaskActions.moveSubtask(try task("c", mac.context), to: 0, in: mac.context)
        GroupReorder.move(try groups(mac), from: IndexSet(integer: 2), to: 0)
        GroupReorder.move(try filters(mac), from: IndexSet(integer: 2), to: 0)
        for _ in 0..<2 { Flipboard.moveSwitchboard(try XCTUnwrap(boards(mac).first { $0.name == "Evening" }), by: -1, in: mac.context) }
        try await meet(mac, phone)
        for device in [mac, phone] {
            XCTAssertEqual(try task("One", device.context).orderedSubtasks.map(\.title), ["c", "a"], device.name)
            XCTAssertEqual(try groups(device).map(\.name), ["Work", "Home"], device.name)
            XCTAssertEqual(try filters(device).map(\.name), ["Soon", "Calls"], device.name)
            XCTAssertEqual(try boards(device).map(\.name), ["Evening", "Morning"], device.name)
        }
    }
}
