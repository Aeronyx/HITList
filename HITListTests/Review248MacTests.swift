#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

@MainActor @Observable private final class CircleModel {
    var isDone = false
    var presses = 0
}

private struct CircleRow: View {
    let model: CircleModel
    var body: some View {
        TaskRowCheckbox(isChecked: model.isDone, color: .gray, answer: .blue, accessibilityLabel: "Complete task") { model.isDone.toggle(); model.presses += 1 }
            .frame(width: 60, height: 60)
    }
}

/// The review of brief 248 on the whole Mac app: presses in quick succession, and what may come between a press and the end of what it
/// began: Undo, another task's card, a deletion that arrives from another device.
@MainActor
final class Review248MacTests: XCTestCase {
    private var stage: MacListStage?
    private var window: NSWindow?

    override func tearDown() async throws {
        stage?.close()
        stage = nil
        window?.contentView = nil
        window?.orderOut(nil)
        window = nil
    }

    /// The app's own loop, turned while an asynchronous test stands aside: in the middle of one no task of the main actor goes on.
    private func rest(_ seconds: TimeInterval) async {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat { try? await Task.sleep(for: .milliseconds(8)) } while ProcessInfo.processInfo.systemUptime < end
    }

    private func task(_ title: String, in context: ModelContext) throws -> TaskItem {
        try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })).first, title)
    }

    private func stored(_ id: UUID, on stage: MacListStage) throws -> TaskItem? {
        // Its container is the stage's, which is kept.
        try ModelContext(stage.container).fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
    }

    /// The place of a task's circle in the window, from its top left.
    private func circle(of task: TaskItem, on stage: MacListStage) throws -> CGPoint {
        for row in 0..<stage.table.numberOfRows {
            guard let view = stage.table.rowView(atRow: row, makeIfNecessary: false), view.numberOfColumns > 0,
                  let cell = view.view(atColumn: 0) as? TaskTableCell, cell.line == .row(task.id) else { continue }
            let place = view.convert(view.bounds, to: nil)
            return CGPoint(x: place.minX + 37, y: stage.content.bounds.height - place.maxY + 19)
        }
        return try XCTUnwrap(nil, "\(task.title) is in no row")
    }

    /// The first click in a list only wakes the row under the mouse, where it is ink: as `MacListStage.check` has it.
    private func press(_ point: CGPoint, on stage: MacListStage) {
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                           context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        _ = NSApp.nextEvent(matching: .applicationDefined, until: Date(), inMode: .default, dequeue: true)
        stage.click(point)
    }

    private func commandZ(on stage: MacListStage) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: stage.window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
        _ = stage.window.performKeyEquivalent(with: event)
    }

    private func pressTheEditorsCircle(in window: NSWindow, count: Int = 1, settle: TimeInterval = 0.04) throws {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let title = try XCTUnwrap(all(XCTUnwrap(window.contentView)).first { ($0 as? NSTextView)?.isFieldEditor == false && !$0.isHiddenOrHasHiddenAncestor }, "the editor's title")
        let place = title.convert(title.bounds, to: nil)
        EventLoop.click(NSPoint(x: place.minX - EditorMetrics.gap - EditorMetrics.iconColumn / 2, y: place.maxY - EditorMetrics.titleLine / 2), in: window, count: count, settle: settle)
    }

    // MARK: Lists

    /// Two clicks on a circle, and two more: completed once; a repeating one goes on by one day, not two.
    func testTwoClicksOnACircleCompleteOnce() throws {
        let today = Calendar.current.startOfDay(for: Date())
        let stage = try MacListStage(tasks: 4) { context in
            context.insert(TaskItem(title: "Every day", dueDate: today, recurrence: .daily))
        }
        self.stage = stage
        let one = try task("Task 01", in: stage.context), daily = try task("Every day", in: stage.context)
        var point = try circle(of: one, on: stage)
        for _ in 0..<3 { press(point, on: stage) }
        stage.wait(1.5)
        XCTAssertEqual(try stored(one.id, on: stage)?.isCompleted, true)
        point = try circle(of: daily, on: stage)
        for _ in 0..<3 { press(point, on: stage) }
        stage.wait(1.5)
        let next = try XCTUnwrap(stored(daily.id, on: stage)?.dueDate)
        XCTAssertEqual(Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: next)).day, 1)
        XCTAssertEqual(try stored(daily.id, on: stage)?.isCompleted, false)
    }

    /// A Flipboard switch that is today's task, and one that wants three flips: two clicks on its row are one flip, and Undo takes that one back.
    func testTwoClicksOnASwitchsRowFlipOnce() throws {
        let stage = try MacListStage(tasks: 2) { context in
            for target in [1, 3] { _ = try Flipboard.createSwitch(title: "Switch \(target)", rule: .daily, flipTarget: target, overdueBecomesTask: true, in: context) }
        }
        self.stage = stage
        for target in [1, 3] {
            let one = try task("Switch \(target)", in: stage.context), due = one.dueDate, point = try circle(of: one, on: stage)
            press(point, on: stage)
            press(point, on: stage)
            stage.wait(1.3)
            let flipped = try XCTUnwrap(stored(one.id, on: stage))
            XCTAssertEqual(flipped.flipCount, target == 1 ? flipped.flipCount : 1, "one flip of three")
            if target == 1 {
                let today = Calendar.current.startOfDay(for: Date())
                XCTAssertEqual(Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: try XCTUnwrap(flipped.dueDate))).day, 1, "due again tomorrow, not the day after")
            }
            commandZ(on: stage)
            stage.wait(0.8)
            let back = try XCTUnwrap(stored(one.id, on: stage))
            XCTAssertEqual(back.flipCount, 0)
            XCTAssertEqual(back.dueDate, due)
        }
    }

    /// The same in the Inbox, whose page has a code of its own, in a Group and in a label's list: two clicks complete once, and Undo on the heels
    /// of a press opens the task again.
    func testTwoClicksInTheOtherLists() throws {
        for name in ["Inbox", "Group", "label"] {
            let container = ModelContainerFactory.preview(), context = container.mainContext, suite = "review-248-\(UUID().uuidString)"
            for task in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(task) }
            let group = Project(name: "Somewhere"), label = TaskLabel(name: "somehow")
            context.insert(group)
            context.insert(label)
            for index in 0..<5 {
                context.insert(TaskItem(title: "Task \(index)", project: name == "Group" ? group : nil, labels: name == "label" ? [label] : []))
            }
            try context.save()
            let list: SidebarItem = name == "Inbox" ? .inbox : name == "Group" ? .project(group.id) : .label(label.id)
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
            let page = HostedMacPage(ListScreen(item: list).popoutHost(popouts, style: .panel).environment(popouts).modelContainer(container))
            defer { page.close() }
            EventLoop.wait(0.6)
            func row(_ title: String) throws -> Int {
                let id = try task(title, in: context).id
                return try XCTUnwrap(page.rows.indices.first { index in
                    HostedMacPage.all(page.rowView(index)).compactMap { $0 as? TaskTableCell }.first?.line == .row(id)
                }, "\(title) in the \(name)")
            }
            func completed(_ title: String) throws -> Bool {
                try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })).first).isCompleted
            }
            let place = page.place(row: try row("Task 1"), x: 37, y: 19)
            page.click(place)
            page.click(place)
            XCTAssertTrue(try completed("Task 1"), name)
            EventLoop.wait(1.5)
            XCTAssertTrue(try completed("Task 1"), name)
            page.click(row: try row("Task 3"), x: 37, y: 19)
            XCTAssertTrue(try completed("Task 3"), name)
            _ = page.window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                                        windowNumber: page.window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                                                        isARepeat: false, keyCode: 6)!)
            EventLoop.wait(1)
            XCTAssertFalse(try completed("Task 3"), "\(name): Undo")
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 5)
            Self.kept.append(container)
        }
    }

    private static var kept: [ModelContainer] = []

    /// And Upcoming, on its board and on its week, found by the color of their circles (nothing else there is of an urgent task's red): a task is
    /// completed once by two clicks, and a repeating one goes on by one day.
    func testTwoClicksInUpcoming() throws {
        let layouts: [(UpcomingLayout, Bool)] = [(.tasks, false), (.tasks, true), (.week, false), (.week, true)]
        let before = AppGroup.defaults.string(forKey: UpcomingLayout.key)
        defer { AppGroup.defaults.set(before, forKey: UpcomingLayout.key) }
        for (layout, repeats) in layouts {
            AppGroup.defaults.set(layout.rawValue, forKey: UpcomingLayout.key)
            let name = "\(layout)\(repeats ? ", repeating" : "")"
            let container = ModelContainerFactory.preview(), context = container.mainContext, suite = "review-248-\(UUID().uuidString)"
            for task in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(task) }
            let today = Calendar.current.startOfDay(for: Date())
            context.insert(TaskItem(title: "Urgent", priority: 1, dueDate: today, recurrence: repeats ? .daily : nil))
            context.insert(TaskItem(title: "Another", dueDate: today))
            try context.save()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
            let page = HostedMacPage(NavigationStack { ListScreen(item: .upcoming) }.popoutHost(popouts, style: .panel).environment(popouts).modelContainer(container),
                                     size: NSSize(width: 1000, height: 640), whole: true)
            defer { page.close() }
            page.window.makeKeyAndOrderFront(nil)
            EventLoop.wait(0.8)
            let ring = try XCTUnwrap(ring(in: page.root), "the circle of an urgent task, \(name)")
            page.click(ring)
            let stored = { try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Urgent" })).first) }
            func days() throws -> Int { try Calendar.current.dateComponents([.day], from: today, to: Calendar.current.startOfDay(for: XCTUnwrap(stored().dueDate))).day ?? -1 }
            if repeats { XCTAssertEqual(try days(), 1, "\(name): the click hit the circle at \(ring)") } else { XCTAssertTrue(try stored().isCompleted, "\(name): the click hit the circle at \(ring)") }
            page.click(ring)
            EventLoop.wait(1.5)
            if repeats { XCTAssertEqual(try days(), 1, name) } else { XCTAssertTrue(try stored().isCompleted, name) }
            Self.kept.append(container)
        }
    }

    /// The middle of the red ring in a view, in its window's coordinates.
    private func ring(in view: NSView) -> NSPoint? {
        guard let layer = view.layer else { return nil }
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Rows from the top, as SwiftUI counts.
        if layer.isGeometryFlipped || view.isFlipped { context.translateBy(x: 0, y: CGFloat(height)); context.scaleBy(x: 1, y: -1) }
        layer.render(in: context)
        func isRed(_ x: Int, _ y: Int) -> Bool {
            let at = (y * width + x) * 4
            return pixels[at] > 150 && Int(pixels[at]) - Int(pixels[at + 1]) > 70 && Int(pixels[at]) - Int(pixels[at + 2]) > 70
        }
        var seen = Set<Int>(), found: [(box: CGRect, count: Int)] = []
        for y in 0..<height {
            for x in 0..<width where isRed(x, y) && !seen.contains(y * width + x) {
                var open = [(x, y)], left = x, right = x, top = y, bottom = y, count = 0
                seen.insert(y * width + x)
                while let (px, py) = open.popLast() {
                    count += 1
                    (left, right, top, bottom) = (min(left, px), max(right, px), min(top, py), max(bottom, py))
                    for dy in -1...1 { for dx in -1...1 {
                        let (nx, ny) = (px + dx, py + dy)
                        guard nx >= 0, ny >= 0, nx < width, ny < height, isRed(nx, ny), seen.insert(ny * width + nx).inserted else { continue }
                        open.append((nx, ny))
                    } }
                }
                found.append((CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1), count))
            }
        }
        // A ring: as wide as it is tall, and hollow.
        guard let ring = found.first(where: { (9...26).contains($0.box.width) && abs($0.box.width - $0.box.height) <= 2 && CGFloat($0.count) < $0.box.width * $0.box.height * 0.6 })?.box else { return nil }
        // The bitmap's first row is the top of what was drawn.
        return NSPoint(x: ring.midX, y: CGFloat(height) - ring.midY)
    }

    /// Six circles one right after the other, and Undo: each is completed, and each is open again.
    func testSixInARowAndUndo() throws {
        let stage = try MacListStage(tasks: 8)
        self.stage = stage
        let tasks = try (0..<6).map { try task(String(format: "Task %02d", $0), in: stage.context) }
        let points = try tasks.map { try circle(of: $0, on: stage) }
        for point in points { press(point, on: stage) }
        stage.wait(0.1)
        for task in tasks { XCTAssertEqual(try stored(task.id, on: stage)?.isCompleted, true, task.title) }
        commandZ(on: stage)
        stage.wait(0.2)
        for task in tasks { XCTAssertEqual(try stored(task.id, on: stage)?.isCompleted, false, task.title) }
        stage.wait(1.5)
        // They stand where they stood, with empty circles, and can be completed again.
        press(try circle(of: tasks[2], on: stage), on: stage)
        stage.wait(0.3)
        XCTAssertEqual(try stored(tasks[2].id, on: stage)?.isCompleted, true)
    }

    /// Undo on the heels of the press: the task is open, its circle is empty again, and the next press completes it.
    func testUndoOnTheHeelsOfThePress() throws {
        let stage = try MacListStage(tasks: 5)
        self.stage = stage
        let one = try task("Task 02", in: stage.context), point = try circle(of: one, on: stage)
        press(point, on: stage)
        commandZ(on: stage)
        stage.wait(0.05)
        XCTAssertEqual(try stored(one.id, on: stage)?.isCompleted, false)
        stage.wait(1)
        XCTAssertEqual(try stored(one.id, on: stage)?.isCompleted, false)
        press(try circle(of: one, on: stage), on: stage)
        stage.wait(0.2)
        XCTAssertEqual(try stored(one.id, on: stage)?.isCompleted, true)
    }

    /// A deletion from another device arrives while the row still shows its check, and while an editor shows its own.
    func testADeletionThatArrivesMeanwhile() async throws {
        let stage = try MacListStage(tasks: 5)
        self.stage = stage
        let sync = SwiftDataSyncStore(container: stage.container)
        func deleteFromElsewhere(_ id: UUID) async throws {
            let key = SyncKey(type: "TaskItem", name: id.uuidString), records = try await sync.records([key]), record = try XCTUnwrap(records.first)
            let stale = try await sync.apply([LocalWrite(key: key, expected: record, record: nil)])
            XCTAssertTrue(stale.isEmpty)
        }
        let one = try task("Task 01", in: stage.context).id
        press(try circle(of: task("Task 01", in: stage.context), on: stage), on: stage)
        try await deleteFromElsewhere(one)
        await rest(1.5)
        commandZ(on: stage)
        await rest(0.5)
        XCTAssertNil(try stored(one, on: stage), "gone, and Undo makes no other of it")

        let two = try task("Task 02", in: stage.context), twoID = two.id
        stage.popouts.open(two)
        await rest(0.8)
        try pressTheEditorsCircle(in: stage.window)
        XCTAssertEqual(try stored(twoID, on: stage)?.isCompleted, true)
        try await deleteFromElsewhere(twoID)
        await rest(1.2)
        XCTAssertNil(stage.popouts.task)
        XCTAssertNil(stage.popouts.state.taskID)
        stage.popouts.undoCompletions(in: stage.context)
        XCTAssertNil(try stored(twoID, on: stage))
    }

    // MARK: The editor

    /// Another task is opened while the first one's check is still seen (a reminder that is clicked): its card stays, and the toast is the first's.
    func testAnotherCardInTheMeantimeStays() throws {
        let stage = try MacListStage(tasks: 4)
        self.stage = stage
        let one = try task("Task 01", in: stage.context), two = try task("Task 02", in: stage.context)
        stage.popouts.open(one)
        stage.wait(0.8)
        try pressTheEditorsCircle(in: stage.window)
        stage.popouts.open(two)
        stage.wait(1.5)
        XCTAssertEqual(stage.popouts.task?.id, two.id)
        XCTAssertEqual(try stored(one.id, on: stage)?.isCompleted, true)
        XCTAssertEqual(try stored(two.id, on: stage)?.isCompleted, false)
        XCTAssertEqual(stage.popouts.toast.completed.map(\.id), [one.id])
    }

    /// What was typed in the title lands with the press, also when the card is closed the next moment.
    func testTypingLandsWithThePress() throws {
        let stage = try MacListStage(tasks: 4)
        self.stage = stage
        let one = try task("Task 01", in: stage.context)
        stage.popouts.open(one)
        stage.wait(0.8)
        let title = try stage.title()
        stage.window.makeFirstResponder(title)
        title.insertText(" and more", replacementRange: NSRange(location: (title.string as NSString).length, length: 0))
        stage.wait(0.1)
        try pressTheEditorsCircle(in: stage.window)
        stage.popouts.closeTask()
        stage.wait(1)
        XCTAssertEqual(try stored(one.id, on: stage)?.title, "Task 01 and more")
        XCTAssertEqual(try stored(one.id, on: stage)?.isCompleted, true)
        XCTAssertEqual(stage.popouts.toast.completed.count, 1, "and the toast comes, once")
    }

    /// A shared task's circle pressed twice: it was completed for everybody, and opened again for everybody, under a toast that says "Completed".
    func testASecondPressInASharedTasksEditorDoesNotOpenItAgain() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Shared Tasks"), shared = try store.addTask(to: list.id, title: "Book the cabin")
        let rows = SharedRows(store: { store }), suite = "review-248-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: rows), container = ModelContainerFactory.preview()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 200, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Color.black.popoutHost(popouts, style: .panel).environment(popouts).modelContainer(container)
            .preferredColorScheme(.dark).frame(width: 900, height: 700))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        EventLoop.wait(0.5)
        popouts.openShared(SharedTaskRef(try XCTUnwrap(rows.row(shared.id))))
        EventLoop.wait(1)
        // Its title is SwiftUI's own field: the circle stands where the editor's measures put it, in a panel 560 pt wide.
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let field = try XCTUnwrap(all(window.contentView!).first { $0 is NSTextField || ($0 as? NSTextView)?.isFieldEditor == false }, "its title")
        let place = field.convert(field.bounds, to: nil)
        let point = NSPoint(x: place.minX - EditorMetrics.gap - EditorMetrics.iconColumn / 2, y: place.maxY - EditorMetrics.titleLine / 2)
        EventLoop.click(point, in: window)
        XCTAssertEqual(store.list(list.id)?.task(shared.id)?.isCompleted, true, "the click hit the circle")
        EventLoop.click(point, in: window, count: 2)
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.toast.completed.map(\.id), [shared.id], "the toast says that it is completed")
        XCTAssertEqual(store.list(list.id)?.task(shared.id)?.isCompleted, true, "and it is")
        withExtendedLifetime(container) {}
    }

    /// Where no list animates a completion (a search's results, the Duo's next days, a checklist), a second press opens the task again, as ever.
    /// For what is left of the 0.4 s the circle says otherwise; then it is empty, as the task is stored.
    func testACircleThatNobodyAnimatesIsRightInTheEnd() throws {
        let model = CircleModel()
        let window = NSWindow(contentRect: NSRect(x: -3000, y: 200, width: 60, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CircleRow(model: model))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        EventLoop.wait(0.4)
        func ink() throws -> Int {
            let layer = try XCTUnwrap(window.contentView?.layer)
            var pixels = [UInt8](repeating: 0, count: 60 * 60 * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 240, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            layer.render(in: context)
            return stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 90 }.count
        }
        let empty = try ink(), point = NSPoint(x: 30, y: 30)
        EventLoop.click(point, in: window, settle: 0.02)
        XCTAssertEqual(model.presses, 1, "the click hit it")
        EventLoop.click(point, in: window, count: 2, settle: 0.02)
        XCTAssertFalse(model.isDone)
        let between = try ink()
        EventLoop.wait(1.2)
        XCTAssertEqual(model.presses, 2)
        let after = try ink()
        print("REVIEW248 circle: empty \(empty), open again within the moment \(between), a second later \(after)")
        XCTAssertLessThan(abs(after - empty), max(12, empty / 4), "empty again: \(after) beside \(empty)")
    }

    // MARK: The log's line

    /// A spoken task is added once its last words have come, a second or two after Return or the pill; VoiceOver presses a circle with no
    /// event at all. The last click or key is not their tap, and nothing was late.
    func testWhatNoClickAskedForJustNowIsNoLateAnswer() throws {
        let stage = try MacListStage(tasks: 2)
        self.stage = stage
        var lines: [String] = []
        let watch = TapWatch(write: { words, fields in lines.append("\(words) \(fields)") })
        // Return, as the app itself takes it from its queue, and then nothing for a while.
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber,
                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        NSApp.postEvent(key, atStart: true)
        _ = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)
        stage.wait(1.2)
        TapAnswer.give(.added, watch: watch, {}, then: {})
        stage.wait(1.6)
        XCTAssertEqual(lines, [], "nobody waited")
    }

    /// One late answer is one line, also when the next circle is pressed within the second that the line waits for its sound.
    func testALateAnswerIsToldOfOnce() {
        var now: TimeInterval = 1000, tapped: TimeInterval = 1000, lines: [String] = []
        let watch = TapWatch(clock: { now }, tappedAt: { tapped }, write: { words, _ in lines.append(words) })
        now += 0.6
        TapAnswer.give(.completed, watch: watch, {}, then: {})
        EventLoop.wait(0.2)
        for _ in 0..<3 {
            tapped = now
            now += 0.01
            TapAnswer.give(.completed, watch: watch, {}, then: {})
            EventLoop.wait(0.1)
        }
        EventLoop.wait(2.5)
        XCTAssertEqual(lines.count, 1, "\(lines)")
    }
}
#endif
