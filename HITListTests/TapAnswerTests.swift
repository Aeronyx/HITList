import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Round 46, brief 248 (George: "it only registers like a full second after I press the empty circle"): what answers a tap is on the screen
/// before the work the tap asks for begins, and nothing is lost for it. Turns, calls and rows are counted here, never milliseconds.
@MainActor
final class TapAnswerTests: XCTestCase {
    #if os(macOS)
    private typealias Stage = MacListStage
    #else
    private typealias Stage = PhoneListStage
    #endif
    private var stage: Stage?
    private var observers: [NSObjectProtocol] = []

    override func tearDown() async throws {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        PressAnswer.lasts = .milliseconds(400)
        stage?.close()
        stage = nil
    }

    // MARK: The order

    /// A circle as the lists have it, in a window of its own: what it has drawn, and what it was asked to do.
    @MainActor private final class Record {
        var drawn: [Bool] = []
        var work: () -> Void = {}
        var press: () -> Void = {}
    }

    private struct Circle: View {
        let record: Record
        @PressAnswer private var isAnswered

        var body: some View {
            let _ = record.drawn.append(isAnswered)
            let _ = record.press = { _isAnswered.give { record.work() } }
            Image(systemName: isAnswered ? "checkmark.circle.fill" : "circle").frame(width: 40, height: 40)
        }
    }

    private func show(_ view: some View, _ body: () throws -> Void) throws {
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: -3000, y: 200, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil }
        #else
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        defer { window.isHidden = true; window.rootViewController = nil }
        #endif
        turn(0.2)
        try body()
    }

    private func turn(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// The circle is drawn full before the work begins, however long that takes, and both are over when the press returns: no turn of the run
    /// loop lies between them in which the app could go to the back, be ended, or hear of another tap.
    func testTheCircleIsFullBeforeTheWorkBegins() throws {
        let record = Record()
        PressAnswer.lasts = .seconds(600)
        try show(Circle(record: record)) {
            XCTAssertEqual(record.drawn.last, false)
            var seen: [Bool?] = []
            record.work = { seen.append(record.drawn.last) }
            record.press()
            XCTAssertEqual(seen, [true], "drawn full, then the work, once, and before the press returns")
        }
    }

    /// A second press does nothing while the first is on its way, also one that comes in the middle of its work.
    func testASecondPressMeanwhileDoesNothing() throws {
        let record = Record()
        PressAnswer.lasts = .seconds(600)
        try show(Circle(record: record)) {
            var works = 0
            record.work = {
                works += 1
                record.press()
            }
            record.press()
            record.press()
            turn()
            record.press()
            XCTAssertEqual(works, 1)
        }
    }

    /// Where nobody says that the task is done (a repeating one is open again, a shared one could not be changed), the circle empties by itself
    /// and can be pressed again.
    func testItEmptiesByItself() throws {
        let record = Record()
        PressAnswer.lasts = .zero
        try show(Circle(record: record)) {
            var works = 0
            record.work = { works += 1 }
            record.press()
            for _ in 0..<200 where record.drawn.last != false { turn() }
            XCTAssertEqual(record.drawn.last, false)
            record.press()
            XCTAssertEqual(works, 2)
        }
    }

    // MARK: In a whole list

    /// What the row of a list shows while its task is being saved is the full circle: that is what the screen has for as long as the save and
    /// everybody who listens to it take.
    func testARowsCircleIsFullWhileItsTaskIsSaved() throws {
        let stage = try Stage(tasks: 12)
        self.stage = stage
        let context = stage.context, before = try circle(3, on: stage)
        var during: [Int] = []
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.willSave, object: nil, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? ModelContext) === context, during.isEmpty, let now = try? self.circle(3, on: stage) else { return }
                during.append(now)
            }
        })
        try press(3, on: stage)
        XCTAssertGreaterThan(before, 0, "a ring to begin with")
        XCTAssertGreaterThan(try XCTUnwrap(during.first, "the press saved"), before * 2, "a full circle during the save, where the ring was \(before)")
        // Saved by then, for the store's other readers: nothing of it is lost if the app is ended now.
        XCTAssertFalse(context.hasChanges)
        let other = ModelContext(stage.container)
        XCTAssertEqual(try other.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted })), 1)
    }

    /// One more in a long Group: the lists build the rows they show, a few times at most, and not the 600 behind them.
    func testAnAddedTaskBuildsOnlyTheRowsOnScreen() throws {
        let group = Project(name: "Long")
        let stage = try Stage(tasks: 600) { context in
            context.insert(group)
            for task in context.insertedModelsArray { (task as? TaskItem)?.project = group }
        }
        self.stage = stage
        let visible = rowsOnScreen(stage), rows = rowCount(stage)
        XCTAssertGreaterThan(visible, 5)
        let before = TaskRowToolChoice.asked
        let card = QuickAddDraft(context: .today, text: "Aaa new #Long")
        _ = try SeveralTasks.add([card], parser: QuickAddParser(knownProjects: [group.name]), groups: [group.name], in: stage.context)
        for _ in 0..<100 where rowCount(stage) == rows { stage.wait(0.05) }
        stage.wait(1)
        XCTAssertEqual(rowCount(stage), rows + 1, "the list has it")
        // (The Mac's table draws it as a picture first: no view at all until the mouse comes near.)
        XCTAssertLessThan(TaskRowToolChoice.asked - before, visible * 6, "of 601 rows, \(visible) are on screen")
    }

    #if os(iOS)
    // MARK: The "+"

    /// The screen grows dark before the card is built: the press is answered in the next frame, however long the card and the first keyboard of
    /// a launch take. Core Animation fades it, so it does not stand still while they do.
    func testThePlusIsAnsweredBeforeItsCardIsBuilt() throws {
        let stage = try Stage(tasks: 12)
        self.stage = stage
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        func shade() -> CALayer? { all(stage.window).first { $0.backgroundColor == .black && $0.layer.animation(forKey: "fade") != nil }?.layer }
        XCTAssertNil(shade())
        stage.popouts.openQuickAdd(.today)
        XCTAssertEqual(shade()?.opacity, QuickAddShade.opacity, "on its way to the screen as the press returns")
        XCTAssertTrue(stage.views(UITextView.self).isEmpty, "the card is still to come")
        for _ in 0..<60 where stage.views(UITextView.self).isEmpty { stage.wait(0.1) }
        XCTAssertFalse(stage.views(UITextView.self).isEmpty)
        XCTAssertTrue(stage.popouts.shadesTheScreen)
        stage.popouts.beginClosingQuickAdd()
        XCTAssertFalse(stage.popouts.shadesTheScreen, "it goes with the card")
        stage.popouts.closeQuickAdd()
        stage.wait(0.5)
        XCTAssertFalse(all(stage.window).contains { $0.backgroundColor == .black && $0.layer.opacity == QuickAddShade.opacity })
    }
    #endif

    // MARK: The editors

    /// A task completed in its editor is saved before the press is over; the card goes, with the toast, when the check has been seen.
    func testAnEditorSavesAtOnceAndClosesLater() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        let suite = "TapAnswerTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter())
        let task = TaskItem(title: "Water the plants")
        context.insert(task)
        try context.save()
        popouts.open(task)
        let closing = PendingClose()
        popouts.complete(taskWithID: task.id, in: context) { closing.finish(after: .seconds(600), $0) }
        XCTAssertTrue(task.isCompleted)
        XCTAssertFalse(context.hasChanges, "saved")
        XCTAssertNotNil(popouts.task, "the card still shows its full circle")
        XCTAssertFalse(popouts.toast.isVisible)
        // The app goes to the back in between, or the card is taken away: what is left to do is done then, and once.
        closing.finish()
        XCTAssertNil(popouts.task)
        XCTAssertEqual(popouts.toast.completed.map(\.id), [task.id])
        closing.finish()
        XCTAssertEqual(popouts.toast.completed.count, 1)
        popouts.undoCompletions(in: context)
        XCTAssertFalse(task.isCompleted, "and Undo finds it")
    }

    // MARK: Who hears of what

    /// The open list reads `inlineKey`, not the whole state: a task that is added, an editor that opens and a card that goes are no reason to
    /// bring all its rows up to date.
    func testTheListHearsOnlyOfItsOwnCard() throws {
        let suite = "TapAnswerTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = ModelContainerFactory.preview(), popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter())
        @MainActor final class Heard { var count = 0 }
        let heard = Heard()
        func listen() {
            withObservationTracking { _ = popouts.inlineKey } onChange: {
                MainActor.assumeIsolated { heard.count += 1 }
            }
        }
        listen()
        popouts.openQuickAdd(.today)
        popouts.closeQuickAdd()
        let task = TaskItem(title: "A")
        container.mainContext.insert(task)
        popouts.open(task)
        popouts.closeTask()
        XCTAssertEqual(heard.count, 0)
        popouts.openQuickAdd(.today, placement: .inline("list"))
        XCTAssertEqual(heard.count, 1)
        XCTAssertEqual(popouts.inlineKey, "list")
        listen()
        popouts.closeQuickAdd()
        XCTAssertEqual(heard.count, 2)
        XCTAssertNil(popouts.inlineKey)
    }

    /// What the app writes down for itself (the text of an open card, which reminders were set) is no setting: the views that show settings
    /// are not drawn again for it. Both ways in read the same.
    func testTheAppsOwnNotesDrawNoView() throws {
        let suite = "TapAnswerTests.\(UUID().uuidString)"
        let settings = try XCTUnwrap(UserDefaults(suiteName: suite)), notes = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        let record = Record()
        struct Reader: View {
            let record: Record
            @AppStorage private var isCompact: Bool
            init(_ record: Record, _ store: UserDefaults) { (self.record, _isCompact) = (record, AppStorage(wrappedValue: false, "compact", store: store)) }
            var body: some View {
                let _ = record.drawn.append(isCompact)
                Text(isCompact ? "compact" : "roomy")
            }
        }
        try show(Reader(record, settings)) {
            let before = record.drawn.count
            notes.set("Buy m", forKey: "card")
            notes.removeObject(forKey: "card")
            notes.set(["a"], forKey: "reminders")
            turn()
            XCTAssertEqual(record.drawn.count, before)
            XCTAssertEqual(settings.stringArray(forKey: "reminders"), ["a"])
            settings.set(true, forKey: "compact")
            turn()
            XCTAssertEqual(record.drawn.last, true)
            XCTAssertTrue(notes.bool(forKey: "compact"))
        }
        // (A build without the app group's entitlement, as GitHub's, has one way in.)
        if AppGroup.defaults !== UserDefaults.standard { XCTAssertFalse(AppGroup.notes === AppGroup.defaults) }
        let key = "TapAnswerTests.note"
        defer { AppGroup.defaults.removeObject(forKey: key) }
        AppGroup.notes.set(7, forKey: key)
        XCTAssertEqual(AppGroup.defaults.integer(forKey: key), 7, "the same suite")
        XCTAssertTrue(PopoutController(center: NotificationCenter()).draftDefaults === AppGroup.notes)
    }

    // MARK: Means

    private func rowsOnScreen(_ stage: Stage) -> Int {
        #if os(macOS)
        stage.table.rows(in: stage.table.visibleRect).length
        #else
        stage.list.visibleCells.count
        #endif
    }

    private func rowCount(_ stage: Stage) -> Int {
        #if os(macOS)
        stage.table.numberOfRows
        #else
        (0..<stage.list.numberOfSections).reduce(0) { $0 + stage.list.numberOfItems(inSection: $1) }
        #endif
    }

    private func press(_ row: Int, on stage: Stage) throws {
        #if os(macOS)
        try stage.check(stage.rowView(row))
        #else
        try stage.check(stage.row(String(format: "Task %02d", row)))
        #endif
    }

    /// How many pixels of the row's circle are covered, as its layers stand.
    private func circle(_ row: Int, on stage: Stage) throws -> Int {
        #if os(macOS)
        let layer = try XCTUnwrap(stage.rowView(row)?.layer)
        #else
        let layer = try XCTUnwrap(stage.row(String(format: "Task %02d", row))).layer
        #endif
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        layer.render(in: context)
        // Brighter than the row's ground and its lines.
        var covered = 0
        for at in stride(from: 0, to: pixels.count, by: 4) {
            let light = Int(pixels[at]) + Int(pixels[at + 1]) + Int(pixels[at + 2]) // in a line of its own: Xcode 26 gives up on the sum inside a closure
            if light > 200 { covered += 1 }
        }
        return covered
    }
}
