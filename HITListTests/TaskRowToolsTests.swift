import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

#if os(macOS)
import AppKit

/// Round 44, brief 230: a row under the mouse shows its handle and its two buttons, and nothing else of the list knows.
@MainActor
final class TaskRowToolsTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var popouts: PopoutController!
    private var page: HostedMacPage!
    private static var kept: [ModelContainer] = []
    private let today = Calendar.current.startOfDay(for: Date())

    override func setUp() async throws {
        try MadeUpMouse.needed()
        container = ModelContainerFactory.preview()
        popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "TaskRowToolsTests")!, sharedRows: SharedRows(store: { nil }))
    }

    override func tearDown() async throws {
        page?.close()
        page = nil
        popouts = nil
        if let container { Self.kept.append(container) }
        container = nil
    }

    // MARK: The lists

    /// The Inbox's rows in its order: the first by priority, and so on.
    @discardableResult
    private func add(_ titles: String..., group: Project? = nil) throws -> [TaskItem] {
        let count = try context.fetchCount(FetchDescriptor<TaskItem>())
        let tasks = titles.enumerated().map { index, title in
            let task = TaskItem(title: title, dueDate: today, project: group)
            task.createdAt = Date(timeIntervalSinceReferenceDate: Double(count + index))
            context.insert(task)
            return task
        }
        try context.save()
        return tasks
    }

    private func open(_ item: SidebarItem = .inbox, size: NSSize = NSSize(width: 700, height: 600)) {
        page?.close()
        page = HostedMacPage(NavigationStack { ListScreen(item: item) }.environment(popouts).modelContainer(container), size: size)
    }

    /// The row as it is drawn, its insets with it.
    private func drawn(_ row: Int) -> NSBitmapImageRep { page.picture(page.rowView(row)) }

    /// Where two pictures of a row differ, in points from the list's left edge and the row's top; nil: nowhere.
    private func change(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, from left: CGFloat = 0, to right: CGFloat = .infinity) -> CGRect? {
        guard let p = a.bitmapData, let q = b.bitmapData, a.bytesPerRow == b.bytesPerRow, a.pixelsHigh == b.pixelsHigh else { return .infinite }
        let scale = CGFloat(a.pixelsWide) / a.size.width, samples = a.samplesPerPixel
        var found = CGRect.null
        for y in 0..<a.pixelsHigh {
            for x in Int(left * scale)..<min(a.pixelsWide, right.isFinite ? Int(right * scale) : .max) {
                let at = y * a.bytesPerRow + x * samples
                guard (0..<3).contains(where: { abs(Int(p[at + $0]) - Int(q[at + $0])) > 6 }) else { continue }
                found = found.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: 1 / scale, height: 1 / scale))
            }
        }
        return found.isNull ? nil : found
    }

    private func isMarked(_ row: Int, at rest: NSBitmapImageRep) -> Bool { change(rest, drawn(row)) != nil }

    // MARK: The mouse itself

    /// What fails while no mouse is felt is no fault of the rows; what fails with one is.
    func testAMouseThatIsLostIsExcusedAndNothingElse() {
        XCTAssertFalse(MadeUpMouse.isLostNow())
        MadeUpMouse.isLostForATest = true
        XCTFail("this one is excused")
        MadeUpMouse.isLostForATest = false
        XCTFail("and so is the rest of the test, whose mouse has gone")
    }

    // MARK: What shows

    func testARowUnderTheMouseShowsItsHandleAndItsButtonsAndNothingElseMoves() throws {
        try add("Water the plants", "Call the plumber", "Buy stamps")
        open()
        let rest = (0..<3).map(drawn), height = page.rect(1).height
        page.hover(row: 1)
        XCTAssertNil(change(rest[0], drawn(0)), "the row above is as it was")
        XCTAssertNil(change(rest[2], drawn(2)), "and the one below")
        XCTAssertEqual(page.rect(1).height, height)
        let hovered = drawn(1)
        let handle = try XCTUnwrap(change(rest[1], hovered, to: 28), "the six dots, left of the checkbox")
        XCTAssertEqual(handle.minX, 16, accuracy: 0.5)
        XCTAssertEqual(handle.width, TaskRowHandle.Dots.size.width, accuracy: 0.5)
        XCTAssertEqual(handle.height, TaskRowHandle.Dots.size.height, accuracy: 0.5)
        let buttons = try XCTUnwrap(change(rest[1], hovered, from: 28), "the two buttons")
        XCTAssertGreaterThan(buttons.minX, 618, "at the right, and nothing between them and the handle has changed: \(buttons)")
        XCTAssertEqual(buttons.maxX, 662.5, accuracy: 1, "ending where a Group's dot does")
        XCTAssertLessThan(buttons.maxY, 9 + 24, "beside the title")
        page.hover(row: 2, leaves: false)
        XCTAssertNil(change(rest[1], drawn(1)), "one row at a time, though the first was never told that the mouse had left")
        XCTAssertTrue(isMarked(2, at: rest[2]))
        page.leave()
        XCTAssertNil(change(rest[2], drawn(2)), "none without the mouse")
    }

    /// Without the mouse a row is, to the pixel, what it was before it had tools.
    func testARowAtRestIsDrawnAsItWas() throws {
        let group = Project(name: "Home")
        context.insert(group)
        let tasks = try add("Water the plants", "Call the plumber", group: group) + add("Buy stamps")
        let pictures = [false, true].map { on in
            page?.close()
            page = HostedMacPage(List { ForEach(tasks) { TaskRow(task: $0, now: self.today, onToggleCompletion: {}) } }.listStyle(.inset).slateList()
                .environment(\.showsTaskRowTools, on).environment(popouts).modelContainer(container))
            return page.picture()
        }
        XCTAssertNil(change(pictures[0], pictures[1]))
        page.hover(row: 1)
        XCTAssertNotNil(change(pictures[0], page.picture()), "the pictures would tell")
    }

    /// Every list that is made of rows, Show completed's and Completed's without a handle.
    func testEveryListsRowsHaveThem() throws {
        let group = Project(name: "Home"), label = TaskLabel(name: "errands"), filter = SavedFilter(name: "Soon", query: "today")
        for model in [group, label, filter] as [any PersistentModel] { context.insert(model) }
        let tasks = try add("Buy stamps", "Call the plumber", group: group)
        for task in tasks { task.labels = [label] }
        let done = try add("Pay the rent", group: group)[0]
        TaskActions.toggleCompletion(done, in: context)
        let search = SidebarSearch()
        search.text = "stamps"
        for item in [SidebarItem.inbox, .today, .project(group.id), .label(label.id), .filter(filter.id), .search, .completed] {
            page?.close()
            page = HostedMacPage(NavigationStack { ListScreen(item: item) }.environment(\.sidebarSearch, search).environment(popouts).modelContainer(container))
            let rest = drawn(0)
            page.hover(row: 0)
            XCTAssertNotNil(change(rest, drawn(0), from: 600), "\(item): the buttons")
            XCTAssertEqual(change(rest, drawn(0), to: 28) != nil, item != .completed, "\(item): the handle")
        }
    }

    /// The strips between two rows belong to one of them, and so does the margin with the handle.
    func testTheWholeRowIsUnderTheMouse() throws {
        try add("One", "Two", "Three", "Four")
        for compact in [false, true] {
            AppGroup.defaults.set(compact, forKey: Preferences.compactRows)
            defer { AppGroup.defaults.removeObject(forKey: Preferences.compactRows) }
            open()
            let height = page.rect(1).height
            for (x, y) in [(18.0, 20.0), (200, 1.5), (200, height - 1.5), (680, height / 2), (18, height - 2)] {
                page.leave()
                let rest = drawn(1)
                page.hover(row: 1, x: x, y: y)
                XCTAssertTrue(isMarked(1, at: rest), "at \(x), \(y) of \(height), compact \(compact)")
            }
        }
    }

    /// A list that scrolls under a mouse at rest takes the marks away with their row, not to the row that the mouse is on.
    func testARowThatScrollsAwayFromTheMouseLetsGo() throws {
        for n in 0..<30 { try add("Task \(n)") }
        open(size: NSSize(width: 700, height: 300))
        let rest = drawn(3)
        page.hover(row: 3, y: 10)
        page.scroll(by: 20)
        XCTAssertTrue(isMarked(3, at: rest), "still under it")
        page.scroll(by: 60)
        XCTAssertFalse(isMarked(3, at: rest))
    }

    /// A list with the mouse in it is not drawn again, nor is any row: `TaskRowToolChoice` is asked once each time a row is.
    func testTheMouseDrawsNoRowAgain() throws {
        let group = Project(name: "Home")
        context.insert(group)
        try add("One", "Two", "Three", "Four", "Five", group: group)
        for item in [SidebarItem.inbox, .today, .project(group.id)] {
            open(item)
            XCTAssertEqual(page.rows.count, 5)
            let before = TaskRowToolChoice.asked
            for row in 1..<4 { page.hover(row: row) }
            XCTAssertEqual(TaskRowToolChoice.asked, before, "\(item)")
            try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first).title += " more"
            try context.save()
            EventLoop.wait(0.3)
            XCTAssertGreaterThan(TaskRowToolChoice.asked, before, "\(item): a change does, so the count counts")
        }
    }

    /// A long title is never covered: the buttons go to the second line, before the Group.
    func testNoTitleIsCovered() throws {
        let group = Project(name: "Home")
        context.insert(group)
        let words = "Ask the neighbours whether they would water the plants on the balcony and in the kitchen while we are away in the spring, and leave them the key"
        try add(String(words.prefix(88)), words, group: group)
        try add("Short")
        open()
        for row in 0..<2 {
            page.hover(row: 2)
            let rest = drawn(row)
            page.hover(row: row)
            let buttons = try XCTUnwrap(change(rest, drawn(row), from: 28), "row \(row)")
            let height = page.rect(row).height
            XCTAssertGreaterThan(buttons.minY, height - 9 - 24, "row \(row): below the title: \(buttons) of \(height)")
            XCTAssertLessThan(buttons.maxX, 640, "row \(row): before the Group's name")
        }
    }

    /// Nor is the lock of a task that is hidden from Claude: the buttons stand before it, as far apart as they are from each other, and a
    /// Group's row and one without have them in the same place.
    func testTheLockIsNotCovered() throws {
        let suite = "TaskRowToolsTests.claude", settings = ClaudeSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), storeSuffix: nil)
        let hidden = HiddenFromClaude.shared, group = Project(name: "Home"), secret = TaskLabel(name: "private")
        (settings.isAllowed, settings.rule) = (true, ClaudeAccessRule(mode: .allExceptHidden))
        HiddenFromClaude.shared = HiddenFromClaude(settings: settings)
        defer {
            HiddenFromClaude.shared = hidden
            settings.defaults.removePersistentDomain(forName: suite)
        }
        context.insert(group)
        context.insert(secret)
        for task in try add("Write to the landlord") + add("Call the doctor", group: group) { task.labels = [secret] }
        try add("Short")
        open()
        for row in 0..<2 {
            page.hover(row: 2)
            let rest = drawn(row)
            page.hover(row: row)
            let buttons = try XCTUnwrap(change(rest, drawn(row), from: 28), "row \(row)")
            XCTAssertLessThan(buttons.maxY, 9 + 24, "beside the title")
            XCTAssertEqual(buttons.maxX, 642.5, accuracy: 1.5, "row \(row): the lock's room before it, which is 652 to 664")
        }
    }

    /// What shows is what the task allows.
    func testWhatShowsIsWhatTheTaskAllows() throws {
        let open = try add("Open")[0], done = try add("Done")[0]
        TaskActions.toggleCompletion(done, in: context)
        let flips = try Flipboard.createSwitch(title: "Floss", rule: .daily, in: context)
        XCTAssertEqual(Self.shows(TaskRowToolChoice(open)), "handle pencil calendar")
        XCTAssertEqual(Self.shows(TaskRowToolChoice(done)), "pencil calendar", "Show completed: no handle")
        XCTAssertEqual(Self.shows(TaskRowToolChoice(flips)), "pencil", "a switch's date moves when it is flipped")
    }

    private static func shows(_ choice: TaskRowToolChoice) -> String {
        [choice.handle ? "handle" : nil, choice.edits ? "pencil" : "eye", choice.reschedules ? "calendar" : nil].compactMap(\.self).joined(separator: " ")
    }

    // MARK: What they do

    func testThePencilOpensTheTaskAndTheCalendarTheRowsOwn() throws {
        let tasks = try add("One", "Two")
        open()
        page.hover(row: 1)
        let y: CGFloat = 9 + 10
        page.click(row: 1, x: 630, y: y)
        XCTAssertEqual(popouts.task?.id, tasks[1].id, "the pencil")
        popouts.closeAll()
        EventLoop.wait(0.2)
        page.hover(row: 0)
        page.click(row: 0, x: 656, y: y)
        EventLoop.wait(0.5)
        XCTAssertNil(popouts.task, "the calendar opens no task")
        let layer = try XCTUnwrap(PickerLayerHost.host(in: page.window))
        XCTAssertNotNil(layer.model.card, "the row's date menu, in the window")
        XCTAssertEqual(layer.model.kind, .date)
        layer.model.dismissCard()
        EventLoop.wait(0.3)
        XCTAssertNil(layer.model.card, "and it goes")
    }

    /// The row is still a row: a click anywhere in it, its margin and its handle too, opens the task as before.
    func testAClickStillOpensTheTask() throws {
        let tasks = try add("One", "Two", "Three")
        open()
        for (row, x) in [(0, 200.0), (1, 20), (2, 300)] {
            page.hover(row: row, x: x)
            page.click(row: row, x: x)
            XCTAssertEqual(popouts.task?.id, tasks[row].id, "row \(row) at \(x)")
            popouts.closeAll()
            EventLoop.wait(0.2)
        }
    }
}
#endif
