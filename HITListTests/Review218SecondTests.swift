import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review 218, second reading. **Each of these failed on 514ed140** and asks for no particular fix (`SyncEngine.hearsWithin` is it). The builder's made-up
/// account and roads, and for iCloud brief 143's pretend one: no network, no real store.
@MainActor
final class Review218SecondTests: XCTestCase {
    private typealias Road = TodoistLastImportTests.Road
    private typealias Device = SyncEngineTwoDeviceTests.Device
    private let now = Date()
    private lazy var day0 = now.addingTimeInterval(-24 * 86_400)
    private lazy var old = day0.addingTimeInterval(-40 * 86_400)
    private lazy var first = MadeUpTodoist.dayZero(now: now, day0: day0)
    private lazy var last = MadeUpTodoist.later(now: now, day0: day0)
    private var folder: URL!
    private var engines: [SyncEngine] = []

    override func setUp() async throws {
        StubTodoist.reset()
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-r218-2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for engine in engines { await engine.stop() }
        engines = []
        StubTodoist.reset()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Undo asks iCloud first

    /// The network goes while iCloud is asked. `CloudKitTransport.fetch` does not throw what "the events answer"
    /// (`isAnsweredByEvents`: a zone's fetch that failed comes as `partialFailure`); it tells `didFetch` the trouble and
    /// returns. `syncWithin` hears no error and says true, Undo goes on without a word, and the line he added on the phone is
    /// lost from both, as before.
    func testAFetchThatStoppedEarlyIsNotTakenForHeard() async throws {
        let (engine, odd, road, phone, onPhone) = try await macOnAnOddRoad()
        try TaskActions.addSubtask("Mine: find the screws", to: try onPhone.task("Build the desk"), in: phone.context)
        try await phone.sync()
        await odd.set(fetchStopsEarly: true)
        let before = try road.top().count
        try await road.undo()
        let trouble = await engine.core.status.lastError
        XCTAssertEqual(trouble, "networkFailure (4)", "setup: the engine knows")
        XCTAssertTrue(road.model.askUnheard, "iCloud was not heard, and he is not asked: “\(road.model.message ?? "-")”")
        XCTAssertEqual(try road.top().count, before, "nothing goes before he answers")
        await odd.set()
        for _ in 0..<3 { await engine.settle(); try await engine.core.syncNow(); await engine.settle(); try await phone.sync() }
        XCTAssertTrue(try onPhone.fetch(TaskItem.self).contains { $0.title == "Mine: find the screws" }, "his line, on the phone where he typed it")
    }

    /// His own walk: the first press takes thousands of completed tasks, and their markers are still going up (6,005 records
    /// took a minute and a half, `dev/SYNC-ENGINE.md`) when he presses the second time. What he waits for is fetched at once;
    /// `syncWithin` waits for the send too, and at its limit he is told "HITList couldn't check iCloud".
    func testASlowSendIsNotTakenForAnICloudThatCouldNotBeChecked() async throws {
        let (engine, odd, road, phone, onPhone) = try await macOnAnOddRoad()
        try TaskActions.addSubtask("Mine: find the screws", to: try onPhone.task("Build the desk"), in: phone.context)
        try await phone.sync()
        road.context.insert(TaskItem(title: "Mine: something to send"))
        try road.context.save()
        await engine.settle()
        await odd.set(sendTakes: .seconds(2))
        let pressed = Date()
        try await road.undo()
        let fetched = await engine.core.status.lastFetchEnded ?? .distantPast
        XCTAssertGreaterThan(fetched, pressed, "setup: iCloud was checked")
        XCTAssertTrue(try road.fetch(TaskItem.self).contains { $0.title == "Mine: find the screws" }, "setup: what the phone had sent is here")
        XCTAssertFalse(road.model.askUnheard, "he is asked “\(TodoistImportModel.unheardTitle)” and told “\(TodoistImportModel.unheardQuestion)”")
    }

    /// "Checking iCloud first…" lasts up to 15 seconds, and the card's Import is offered all the while. Pressed, it makes a new
    /// import; the Undo he had confirmed ("Remove 44 tasks", of the first import) then takes that one instead.
    func testImportPressedWhileICloudIsAskedIsNotWhatUndoTakes() async throws {
        let road = Road("import-meanwhile", folder: folder, now: now)
        try await road.firstImport(first, on: day0, recordsMatches: true)
        let gate = Gate()
        road.hearFirst = { await gate.wait() }
        road.model = road.makeModel()
        try await road.connect(last)
        let confirmed = try XCTUnwrap(road.model.receipt)
        let undo = Task { await road.model.undoShowingWork(context: road.context) }
        while !road.model.isHearing { await Task.yield() }
        // As the card offers it (`TodoistImportCard.buttons`: its three conditions).
        if road.model.phase == .preview, road.model.completedReading == nil, road.model.plan?.hasWork == true { await road.model.run(context: road.context) }
        let imported = Set(TodoistImporter.loadReceipts(at: road.receiptURL).flatMap(\.taskIDs)).subtracting(confirmed.taskIDs)
        gate.open(true)
        await undo.value
        let here = Set(try road.top().map(\.id))
        XCTAssertEqual(imported.subtracting(here).count, 0, "of the \(imported.count) tasks he just imported, taken by the Undo he confirmed for the first import; “\(road.model.message ?? "-")”")
    }

    // MARK: The orange line

    /// With completed tasks asked for while an import is here, "N more are open there but not here" counts what the import
    /// holds back and not what is new there and waits for the switch: on the made-up account it says 4 of 11.
    func testTheOrangeLineCountsWhatIsNotHereWithCompletedTasksOn() async throws {
        let road = Road("switch-on", folder: folder, now: now)
        try await road.firstImport(first, on: day0)
        TaskActions.delete(try road.task("Email Sam"), in: road.context)
        try await road.connect(last, completed: true)
        let line = try XCTUnwrap(road.model.earlierImport?.line)
        // By hand: each task or sub-task open in Todoist whose title no open task or line here has.
        let titles = Set(try road.fetch(TaskItem.self).filter { !$0.isCompleted }.map(\.title))
        let renamed: Set<String> = ["Fix the shelf in the hall", "USB-C charger"]
        let notHere = last.items.compactMap { $0["content"] as? String }.filter { !titles.contains($0) && !renamed.contains($0) }
        XCTAssertTrue(line.contains(" \(notHere.count) more are open there but not here."), "\(notHere.count) are open there and not here (\(notHere.sorted())); it says: \(line)")
    }

    /// A task of his own, with lines of his own, that 0.9.22 or 0.9.23 matched by title: nothing of an import, and not "added
    /// to". The line after Undo gives that as the reason it stays.
    func testTheLineAfterUndoKnowsATaskOfHisOwn() async throws {
        let road = Road("own-with-lines", folder: folder, now: now)
        let mine = TaskItem(title: "Groceries")
        road.context.insert(mine)
        try TaskActions.addSubtask("Bread", to: mine, in: road.context)
        var account = first
        account.items = []
        account.add("g", "Groceries", in: "inbox", added: old)
        account.add("other", "Something else", in: "inbox", added: old)
        try await road.firstImport(account, on: day0, recordsMatches: true)
        while TodoistImporter.loadReceipt(at: road.receiptURL) != nil { try await road.undo() }
        XCTAssertEqual(try road.top().map(\.title), ["Groceries"], "setup: only his own is left")
        try await road.connect(account)
        XCTAssertFalse(road.model.earlierImport?.line?.contains("because you had added to it") == true, "his own from the start: \(road.model.earlierImport?.line ?? "-")")
    }

    // MARK: The odd road

    /// The pretend iCloud's transport with two things the real one does and it cannot: a fetch whose trouble is told and not
    /// thrown, and a send that takes its time.
    actor OddTransport: SyncTransport {
        private let inner: FakeTransport
        private var delegate: (any SyncTransportDelegate)?
        private var fetchStopsEarly = false
        private var sendTakes: Duration?

        init(_ inner: FakeTransport) { self.inner = inner }
        func set(fetchStopsEarly: Bool = false, sendTakes: Duration? = nil) { self.fetchStopsEarly = fetchStopsEarly; self.sendTakes = sendTakes }

        func start(delegate: any SyncTransportDelegate) async { self.delegate = delegate; await inner.start(delegate: delegate) }
        func stop() async { await inner.stop() }
        func pending() async -> [PendingChange] { await inner.pending() }
        func add(_ changes: [PendingChange]) async { await inner.add(changes) }
        func remove(_ changes: [PendingChange]) async { await inner.remove(changes) }
        func reset() async { await inner.reset() }
        func fetch() async throws {
            guard fetchStopsEarly else { return try await inner.fetch() }
            await delegate?.handle(.willFetch)
            await delegate?.handle(.didFetch(error: "networkFailure (4)"))
        }
        func send() async throws {
            if let sendTakes { try? await Task.sleep(for: sendTakes) }
            try await inner.send()
        }
    }

    @MainActor
    private final class Gate {
        private var waiting: CheckedContinuation<Bool, Never>?
        private var answer: Bool?
        func wait() async -> Bool {
            if let answer { return answer }
            return await withCheckedContinuation { waiting = $0 }
        }
        func open(_ heard: Bool) { answer = heard; waiting?.resume(returning: heard); waiting = nil }
    }

    /// A Mac on that road and a phone, on one pretend iCloud, both holding the first import; Undo on the Mac asks as the app
    /// does (`TodoistImportModel.hearing`), with a limit a test can wait for.
    private func macOnAnOddRoad() async throws -> (engine: SyncEngine, odd: OddTransport, road: Road, phone: Device, onPhone: Road) {
        let cloud = FakeCloud(), container = ModelContainerFactory.preview()
        var odd: OddTransport!
        let engine = SyncEngine(container: container, ledger: .inMemory(), storeURL: nil, board: SyncEngineBoard(), backUp: { _ in }) { ledger in
            odd = OddTransport(FakeTransport(cloud: cloud, device: "Mac", state: ledger))
            return odd
        }
        let phone = Device("Phone", cloud: cloud)
        phone.engine.echo = nil
        engines += [engine, phone.engine]
        await engine.start()
        await phone.start()
        let road = Road("mac", folder: folder, now: now, container: container), onPhone = Road("phone", folder: folder, now: now, container: phone.container)
        try await road.firstImport(first, on: day0)
        await engine.settle()
        try await engine.core.syncNow()
        await engine.settle()
        try await phone.sync()
        XCTAssertEqual(try onPhone.open(), try road.open(), "setup")
        road.hearFirst = { await engine.hearsWithin(.milliseconds(600), reason: "Undo last import") }
        road.model = road.makeModel()
        return (engine, odd, road, phone, onPhone)
    }
}
