import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Round 45, brief 240: who asks the app's engine for a sync, and what they are told (`SyncEngine+Asking`). A device on a
/// pretend iCloud; what must not wait for a minute of silence is on a clock these tests move by hand.
@MainActor
final class SyncEngineAskingTests: XCTestCase {
    private var cloud: FakeCloud!
    private var phones: [Phone] = []
    private var watch: Task<Void, Never>?

    override func setUp() async throws {
        cloud = FakeCloud()
        phones = []
        // Nothing here waits for good. What still stands after three minutes has failed, and all that hangs goes on, so that the
        // tests after this one have their turn (one that stood still took the whole suite with it).
        watch = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(180))) != nil else { return }
            XCTFail("it stood still for three minutes")
            while !Task.isCancelled {
                for phone in self?.phones ?? [] { await phone.letEverythingGo() }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    override func tearDown() async throws {
        watch?.cancel()
        for phone in phones { await phone.engine.stop() }
        phones = []
        cloud = nil
    }

    // MARK: - A phone

    @MainActor
    private struct Phone {
        let engine: SyncEngine
        let road: SlowStart
        var fake: FakeTransport { road.fake }
        let clock: ManualSyncClock
        let place: SyncPlace
        let board: SyncEngineBoard
        let lines: Lines
        var context: ModelContext { engine.container.mainContext }
        func titles() throws -> [String] { try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted() }

        /// Whether a request hangs whose patience is being counted (`seconds` to go). The clock is asked first: whoever an
        /// `advance` wakes is off it in the same breath, while "it hangs" stays true of the last request until that one has been
        /// given up. The other way round the two answers may be of two requests, and a clock moved on then runs ahead of the one
        /// whose patience has just begun: its time never comes.
        func hangs(for seconds: TimeInterval? = nil) async -> Bool {
            guard clock.asleep > 0, seconds == nil || clock.untilNext == seconds else { return false }
            return await fake.isHanging
        }

        func letEverythingGo() async {
            await road.open()
            await fake.hangNoMore()
            await fake.letGo()
            clock.advance(by: 60)
        }
    }

    final class Lines { var all: [String] = [] }

    /// `isOpen` false: the engine's start waits until `road.open()`, as on a phone with ten thousand records to read.
    private func phone(isOpen: Bool = true, pumps: Bool = false, ladder: [TimeInterval] = SyncPump.ladder, inFront: Bool = true,
                       awake: SyncAwake? = nil, ledger: SyncLedgerStore = .inMemory()) -> Phone {
        var road: SlowStart!
        let clock = ManualSyncClock(), board = SyncEngineBoard()
        let place = SyncPlace(SyncSurroundings(isReachable: true, path: "wifi", isInFront: inFront))
        let cloud = self.cloud!
        let engine = SyncEngine(container: ModelContainerFactory.preview(), ledger: ledger, storeURL: nil, board: board, backUp: { _ in },
                                drivesSync: pumps, ladder: ladder, patience: .standard, time: clock, place: place, awake: awake) { ledger in
            road = SlowStart(FakeTransport(cloud: cloud, device: "Phone", state: ledger), isOpen: isOpen)
            return road
        }
        let lines = Lines()
        engine.echo = { lines.all.append($0) }
        let phone = Phone(engine: engine, road: road, clock: clock, place: place, board: board, lines: lines)
        phones.append(phone)
        return phone
    }

    /// Another device's task, waiting in iCloud.
    private func fromTheMac(_ title: String, id: UUID = UUID()) async {
        let record = SyncSchema.filled(SyncRecord(type: "TaskItem", name: id.uuidString,
                                                  fields: ["title": .string(title), "createdAt": .date(Date()), "updatedAt": .date(Date())]))
        await cloud.poke(record.key, record.fields.mapValues { Optional($0) })
    }

    /// Lets everybody have their turn until `condition` holds: a minute at the most, on a Mac with others at work.
    private func until(_ what: String, at state: () -> String = { "" }, _ condition: () async -> Bool, file: StaticString = #filePath,
                       line: UInt = #line) async {
        let end = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < end {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("never: \(what) \(state())", file: file, line: line)
    }

    /// Until a request hangs whose patience, `seconds`, begins to be counted now (`Phone.hangs`).
    private func untilItHangs(_ phone: Phone, for seconds: TimeInterval, line: UInt = #line) async {
        await until("it hangs", at: { "\(phone.clock.asleep) asleep, the next for \(phone.clock.untilNext ?? -1) s" },
                    { await phone.hangs(for: seconds) }, line: line)
    }

    // MARK: - A push that launches the app

    /// George's iPhone, 14 times in three days: a push launches the app, the engine is still reading its memory, the push is
    /// told "not finished" the moment it is heard of, and iOS suspends the app before the launch's own sync has fetched. Now
    /// the push waits for the start and gets the answer of the sync that ends it.
    func testAPushThatLaunchesTheAppGetsTheAnswerOfTheSyncThatEndsTheStart() async throws {
        await fromTheMac("From the Mac")
        let phone = phone(isOpen: false)
        phone.engine.begin()
        // As the system hands it over: in the same breath as the launch.
        var answer: SyncEngine.Answer?
        let push = Task { answer = await phone.engine.syncWithin(20, reason: "a push") }
        await until("the start waits") { await phone.road.isWaiting }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertNil(answer, "the system is not told that we are done while nothing has been fetched")
        await phone.road.open()
        await push.value
        XCTAssertEqual(answer, .done)
        XCTAssertEqual(try phone.titles(), ["From the Mac"], "what the push was about is here before the system hears that we are done")
        XCTAssertTrue(phone.lines.all.contains { $0.hasPrefix("Sync for a push: done (after ") && $0.hasSuffix("the engine was still starting)") }, "\(phone.lines.all)")
    }

    /// Everybody who can come before the start has ended: the background refresh, the ring's captures and Claude's changes all
    /// ask by the same door; Undo last import asks for a fetch; the app coming forward owes nothing.
    func testWhoeverComesWhileTheEngineStartsWaitsForIt() async throws {
        await fromTheMac("From the Mac")
        let phone = phone(isOpen: false)
        phone.engine.begin()
        let engine = phone.engine
        let refresh = Task { await engine.syncWithin(20, reason: "the background refresh") }
        let captures = Task { await engine.syncWithin(20, reason: "the Stream ring's captures") }
        let undo = Task { await engine.hearsWithin(20, reason: "Undo last import") }
        engine.cameForward()
        engine.networkReturned()
        engine.networkLives(.push)
        await until("the start waits") { await phone.road.isWaiting }
        await phone.road.open()
        let answers = await (refresh.value, captures.value, undo.value)
        XCTAssertEqual(answers.0, .done)
        XCTAssertEqual(answers.1, .done)
        XCTAssertTrue(answers.2, "iCloud was heard")
        XCTAssertEqual(try phone.titles(), ["From the Mac"])
        XCTAssertFalse(phone.lines.all.contains { $0.contains("stopped") }, "\(phone.lines.all)")
    }

    /// The start itself takes longer than the system gives: out of time, and the log says at what. What was begun goes on.
    func testAStartThatOutlastsTheTimeSaysSo() async throws {
        let phone = phone(isOpen: false)
        phone.engine.begin()
        let push = Task { await phone.engine.syncWithin(25, reason: "a push") }
        await until("its time is counted") { phone.clock.untilNext == 25 }
        phone.clock.advance(by: 25)
        let answer = await push.value
        XCTAssertEqual(answer, .outOfTime("still starting"))
        XCTAssertTrue(phone.lines.all.contains { $0.hasPrefix("Sync for a push: out of time, still starting") }, "\(phone.lines.all)")
        await fromTheMac("From the Mac")
        await phone.road.open()
        await until("the start ends with its sync all the same") { (try? phone.titles()) == ["From the Mac"] }
    }

    /// Out of time, or stopped and why: the log says which.
    func testTheAnswerSaysWhetherItWasOutOfTimeOrStoppedAndWhy() async throws {
        let phone = phone()
        await phone.engine.start()
        await phone.fake.hang()
        let push = Task { await phone.engine.syncWithin(10, reason: "a push") }
        await until("it hangs") { await phone.fake.isHanging && phone.clock.asleep == 2 && phone.board.status?.state == .fetching }
        phone.clock.advance(by: 10)
        let late = await push.value
        XCTAssertEqual(late, .outOfTime("still waiting for what iCloud has"))
        await phone.fake.letGo()
        await until("it goes on and ends") { await phone.engine.core.status.state == .idle }

        await phone.fake.trouble(SyncTrouble(.account, "iCloud needs you to sign in again", detail: "accountTemporarilyUnavailable"))
        let stopped = await phone.engine.syncWithin(20, reason: "a push")
        XCTAssertEqual(stopped, .stopped("iCloud needs you to sign in again (accountTemporarilyUnavailable)"))

        await cloud.setAccount(nil, for: "Phone")
        await phone.fake.noticeChanges()
        let held = await phone.engine.syncWithin(20, reason: "a push")
        XCTAssertEqual(held, .stopped(SyncHold.noAccountWords))
        XCTAssertEqual(phone.lines.all.filter { $0.hasPrefix("Sync for a push: ") }.map { String($0.dropFirst(17).prefix(11)) },
                       ["out of time", "stopped: iC", "stopped: No"])
    }

    func testAnEngineThatDoesNotRunSaysSoAtOnce() async throws {
        let phone = phone()
        let before = await phone.engine.syncWithin(20, reason: "a push")
        XCTAssertEqual(before, .stopped("the engine does not run"))
        let undo = await phone.engine.hearsWithin(20, reason: "Undo last import")
        XCTAssertFalse(undo)
    }

    // MARK: - A request that hangs, with the app's own engine

    /// 23:18 to 23:28 on the phone: the pump, the app in front again and a push each queued behind a request that took a
    /// minute to fail. The hanging one is given up for them, and one sync serves them all.
    func testAPushGivesUpTheRequestThatHangsAndIsAnsweredAtOnce() async throws {
        let phone = phone()
        await phone.engine.start()
        await phone.fake.hang()
        let stuck = Task { await phone.engine.syncNow(reason: "a change waiting") }
        await until("it hangs") { await phone.hangs() }
        phone.clock.advance(by: 5)
        await fromTheMac("From the Mac")
        phone.engine.networkLives(.push)
        let answer = await phone.engine.syncWithin(20, reason: "a push")
        XCTAssertEqual(answer, .done)
        XCTAssertEqual(try phone.titles(), ["From the Mac"])
        let first = await stuck.value
        XCTAssertEqual(first, .done, "the one that hung was tried again, and nobody heard of trouble")
        XCTAssertTrue(phone.lines.all.contains { $0.hasPrefix("Fetch given up after 5.0 s: a push came, try 1 of 3, again now") }, "\(phone.lines.all)")
    }

    /// 23:39:51: the failure of a request from eleven minutes before was told as the phone was taken out. Nobody hears of it.
    func testWhatWasUnderWayWhenThePhoneWasPutAwayIsNotToldWhenItIsTakenOut() async throws {
        let phone = phone()
        await phone.engine.start()
        await phone.fake.hang()
        let stuck = Task { await phone.engine.syncNow(reason: "a change waiting") }
        await until("it hangs") { await phone.hangs() }
        phone.clock.standStill(for: 640) // suspended
        await fromTheMac("From the Mac")
        await phone.fake.letGo(failing: true) // what the system had kept for us
        phone.engine.cameForward()
        await until("it is here") { (try? phone.titles()) == ["From the Mac"] }
        _ = await stuck.value
        await phone.engine.settle()
        XCTAssertNil(phone.board.status?.lastError)
        XCTAssertFalse(phone.lines.all.contains { $0.hasPrefix("A fetch stopped early") }, "\(phone.lines.all)")
    }

    /// A fetch that never returned left the status at "fetching", and the pump waited for an end that did not come.
    func testThePumpGoesOnAfterARequestThatNeverEnds() async throws {
        let phone = phone(pumps: true)
        await phone.engine.start()
        await phone.engine.settle()
        await phone.fake.hang()
        phone.context.insert(TaskItem(title: "Buy milk"))
        try phone.context.save()
        await until("its second is counted") { phone.clock.untilNext == 1 }
        phone.clock.advance(by: 1)
        await untilItHangs(phone, for: 15)
        phone.clock.advance(by: 15)
        await until("the task is in iCloud") { await self.cloud.records().contains { $0.record.key.type == "TaskItem" } }
        await until("nothing waits") { phone.board.status?.waiting == 0 && phone.board.status?.state == .idle }
    }

    /// The app's own delete, SwiftData's own note of it: a task made by mistake and deleted in the second it is on its way to iCloud.
    /// iCloud's "saved" came after the deletion was taken down, wiped it, and the task was back on every device (the review of
    /// brief 240; `SyncCoreUnderWayTests`).
    func testATaskDeletedWhileItIsOnItsWayStaysDeleted() async throws {
        let phone = phone()
        await phone.engine.start()
        let task = TaskItem(title: "By mistake")
        let key = SyncSchema.key(SyncSchema.taskItem, id: task.id)
        phone.context.insert(task)
        try phone.context.save()
        await phone.engine.settle()
        await phone.fake.hang(after: 1, onceTaken: true) // the fetch goes through, and iCloud takes the save
        let sync = Task { await phone.engine.syncNow(reason: "a change waiting") }
        await until("it is on its way") { await phone.fake.isHanging }
        TaskActions.delete(task, in: phone.context)
        await phone.engine.settle()
        await phone.fake.letGo()
        _ = await sync.value
        for _ in 0..<2 {
            await phone.engine.syncNow(reason: "a test")
            await phone.engine.settle()
        }
        XCTAssertEqual(try phone.titles(), [], "it came back")
        let there = await cloud.record(key)
        XCTAssertEqual(there?.record.isDeleted, true)
        XCTAssertEqual(phone.board.status?.isSynced, true)
    }

    // MARK: - The evening of 2026-12-30

    /// A VPN that is up and carries nothing, for twenty-nine minutes, with the app in front; then it carries again, and nothing
    /// says so. No request waits longer than its time, no two requests are more than half a minute apart, the person is told
    /// once and never in red, and what another device sent is here within a minute and a half of the network's return, with
    /// nobody asking. (On the phone every request took a minute, and the next would have been ten minutes away.)
    func testAfterHalfAnHourOverADeadVPNThePhoneFindsItsWayBackByItself() async throws {
        let phone = phone(pumps: true)
        await phone.engine.start()
        await phone.engine.settle()
        await phone.fake.hangAlways()
        phone.engine.cameForward()
        /// Everybody has done what there is to do at this moment: a request hangs and only its patience is counted, or nothing
        /// runs and only the pump's wait is, or all is well and nothing is.
        func quiet() async {
            await until("everybody waits", at: { "\(phone.clock.now) s: \(String(describing: phone.board.status?.state)), \(phone.clock.asleep) asleep, \(phone.lines.all.suffix(6))" }) {
                await phone.engine.settle()
                guard phone.engine.syncsAsked == 0 else {
                    // In this order: a patience that is counted now is the newest request's, and so is what hangs after it.
                    guard phone.clock.asleep == 1 else { return false }
                    return await phone.fake.isHanging
                }
                guard phone.board.status?.state == .idle else { return false }
                return phone.clock.asleep == (phone.board.status?.lastError == nil ? 0 : 1)
            }
        }
        var begun: [TimeInterval] = [], seen = await phone.fake.hangs
        await until("the first is under way") { phone.engine.syncsAsked > 0 }
        await quiet()
        while phone.clock.now < 29 * 60 {
            let hangs = await phone.fake.hangs
            if hangs > seen { begun.append(phone.clock.now); seen = hangs }
            phone.clock.advance(by: min(try XCTUnwrap(phone.clock.untilNext), 29 * 60 - phone.clock.now))
            await quiet()
        }
        XCTAssertGreaterThan(begun.count, 40, "it goes on trying")
        let gaps = zip(begun.dropFirst(), begun).map { $0 - $1 }
        XCTAssertEqual(Array(gaps.prefix(12)), [15, 16, 15, 65, 15, 45, 15, 90, 15, 45, 15, 90],
                       "15 s for a try, a minute for every fourth in a row, and waits of 1, 5, 30 and then always 30 s")
        XCTAssertLessThanOrEqual(try XCTUnwrap(gaps.max()), 90)
        let trouble = try XCTUnwrap(phone.board.status?.trouble)
        XCTAssertEqual(trouble.kind, .network)
        let marks = SyncEngineMarks.state(status: phone.board.status, account: .available, isOnline: true, errorSince: Date().addingTimeInterval(-1700),
                                          nextTry: phone.board.nextTry, now: Date())
        XCTAssertTrue(marks.summary().hasPrefix("Can't reach iCloud. Trying again"), marks.summary())
        XCTAssertEqual(SyncWords.tunnelNote(trouble: trouble, unanswered: phone.board.unanswered, hasTunnel: true, isOnline: true), SyncWords.tunnelNote)
        XCTAssertFalse(phone.lines.all.contains { $0.contains("CKError") })

        // It carries again. What is under way hangs on: nobody tells it.
        await phone.fake.hangNoMore()
        await fromTheMac("From the Mac")
        let back = phone.clock.now
        while (try? phone.titles()) != ["From the Mac"], phone.clock.now - back < 600 {
            await quiet()
            if (try? phone.titles()) == ["From the Mac"] { break }
            phone.clock.advance(by: try XCTUnwrap(phone.clock.untilNext))
        }
        XCTAssertEqual(try phone.titles(), ["From the Mac"])
        XCTAssertLessThanOrEqual(phone.clock.now - back, 90)
        await phone.engine.settle()
        XCTAssertNil(phone.board.status?.lastError)
        XCTAssertNil(phone.board.nextTry)
        XCTAssertEqual(phone.board.unanswered, 0)
    }

    /// The same, and he turns the VPN off (another path), or a push comes: there and then.
    func testTheVPNTurnedOffOrAPushEndsItAtOnce() async throws {
        for sign in [SyncSign.path, .push] {
            cloud = FakeCloud()
            let phone = phone(pumps: true)
            await phone.engine.start()
            await phone.fake.hangAlways()
            let sync = Task { await phone.engine.syncNow(reason: "a test") }
            for _ in 0..<2 {
                await untilItHangs(phone, for: 15)
                phone.clock.advance(by: 15)
            }
            _ = await sync.value
            await until("the next is under way") {
                if await phone.fake.isHanging { return true }
                if let next = phone.clock.untilNext { phone.clock.advance(by: next) }
                return false
            }
            await phone.fake.hangNoMore()
            await fromTheMac("From the Mac")
            phone.clock.advance(by: 4)
            let then = phone.clock.now
            phone.engine.networkLives(sign)
            await until("\(sign): it is here") { (try? phone.titles()) == ["From the Mac"] }
            XCTAssertEqual(phone.clock.now, then, "\(sign): no second went by")
        }
    }

    /// Whatever has gone wrong, in whatever order, with whoever asking meanwhile: once the line lives, what waits goes and the trouble
    /// ends by itself. Nobody comes forward, no push arrives, nothing says that the network is back.
    func testTheEngineFindsItsWayBackFromAnythingWithNobodyAsking() async throws {
        for seed in 1...UInt64(TestDepth.of(6, whole: 100)) {
            var random = SimRandom(seed: seed)
            cloud = FakeCloud()
            let phone = phone(pumps: true, inFront: seed % 2 == 0)
            phone.engine.begin()
            var made = 0
            for _ in 0..<60 {
                switch random.below(16) {
                case 0..<3:
                    made += 1
                    phone.context.insert(TaskItem(title: "Task \(made)"))
                    try phone.context.save()
                case 3: await phone.fake.hang(after: random.below(3), onceTaken: random.chance(50))
                case 4: await phone.fake.letGo(failing: random.chance(50))
                case 5: await phone.fake.setNetwork(up: random.chance(50))
                case 6:
                    let kind = SyncTrouble.Kind.allCases[random.below(SyncTrouble.Kind.allCases.count)]
                    await phone.fake.trouble(SyncTrouble(kind, "x", retryAfter: random.chance(50) ? Double(1 + random.below(90)) : nil), times: 1 + random.below(3))
                case 7: phone.engine.cameForward()
                case 8: phone.engine.networkLives(SyncSign.allCases[random.below(SyncSign.allCases.count)])
                case 9: Task { await phone.engine.syncWithin(25, reason: "a push") }
                case 10: phone.place.inFront(random.chance(50)); phone.engine.seenChanged()
                case 11: phone.clock.standStill(for: Double(random.below(700)))
                default:
                    try await Task.sleep(for: .milliseconds(random.below(3)))
                    phone.clock.advance(by: [0.5, 1, 5, 15, 40, 120][random.below(6)])
                }
                for _ in 0..<random.below(30) { await Task.yield() }
            }
            // The line lives, and only time goes by.
            await phone.fake.hangNoMore()
            await phone.fake.troubleNoMore()
            await phone.fake.setNetwork(up: true)
            phone.place.path(isReachable: true, "wifi", hasTunnel: false)
            await phone.fake.letGo(failing: true)
            let healed = phone.clock.now
            var isWell = false
            for _ in 0..<4000 where !isWell {
                await phone.engine.settle()
                if let status = phone.board.status, phone.engine.syncsAsked == 0, status.isSynced { isWell = true; break }
                try await Task.sleep(for: .milliseconds(1))
                if let next = phone.clock.untilNext { phone.clock.advance(by: max(0, min(next, 30))) }
            }
            let there = await cloud.records().filter { $0.key.type == "TaskItem" }.count
            XCTAssertTrue(isWell, "seed \(seed), \(phone.clock.now - healed) s on: \(String(describing: phone.board.status)), \(phone.lines.all.suffix(6))")
            XCTAssertEqual(there, made, "seed \(seed)")
            // Ten minutes is the pump's longest wait, behind other apps, and a try that hung or iCloud's own limit comes on top. And the clock
            // goes on by up to half a minute for each millisecond of ours, also while a busy Mac is still at the work: 1,258 s once.
            XCTAssertLessThan(phone.clock.now - healed, 2400, "seed \(seed)")
        }
    }

    // MARK: - Signs

    /// A sign is a reason to ask where something is owed, and none where all is well: a phone that walks from Wi-Fi to
    /// cellular ten times a day asks iCloud nothing for it.
    func testASignAsksOnlyWhereSomethingIsOwed() async throws {
        let phone = phone(pumps: true, ladder: [60])
        await phone.engine.start()
        await phone.engine.settle()
        let quiet = await phone.fake.deliveredCount
        for sign in [SyncSign.path, .answer, .unlocked, .push] { phone.engine.networkLives(sign) }
        try await Task.sleep(for: .milliseconds(150))
        let still = await phone.fake.deliveredCount
        XCTAssertEqual(still, quiet)
        XCTAssertEqual(phone.engine.pumpedSyncs, 0)
        // Something waits, and its turn is a minute away: another path is a reason to go now.
        phone.context.insert(TaskItem(title: "Buy milk"))
        try phone.context.save()
        await phone.engine.settle()
        await until("it waits") { phone.board.status?.waiting == 1 }
        phone.engine.networkLives(.path)
        await until("it is in iCloud") { await self.cloud.records().contains { $0.record.key.type == "TaskItem" } }
    }

    /// The relay answers every few seconds while iCloud does not: that is not a sync each time.
    func testOurOwnRelaysAnswersAskNowAndThenOnly() async throws {
        let phone = phone(pumps: true, ladder: [60])
        await phone.engine.start()
        await phone.fake.trouble(SyncTrouble(.other, "Something"), times: 100)
        await phone.engine.syncNow(reason: "a test")
        await until("trouble") { phone.board.status?.trouble != nil }
        for _ in 0..<20 {
            phone.engine.networkLives(.answer)
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(phone.engine.pumpedSyncs, 1)
    }

    /// A Mac that wakes in front of its person comes forward and is awake again: one sync, not two.
    func testAMacThatWakesInFrontAsksOnce() async throws {
        let phone = phone(pumps: true)
        await phone.engine.start()
        await phone.engine.settle()
        await fromTheMac("From the Mac")
        phone.engine.cameForward()
        phone.engine.networkLives(.front)
        await until("it is here") { (try? phone.titles()) == ["From the Mac"] }
        await until("and all is quiet") { phone.engine.syncsAsked == 0 && phone.clock.asleep == 0 }
        XCTAssertEqual(phone.engine.pumpedSyncs, 0)
        // Behind other apps only the second is said, and it is a reason of its own.
        await fromTheMac("From the Mac, later")
        phone.engine.networkLives(.front)
        await until("it is here too") { ((try? phone.titles()) ?? []).count == 2 }
        XCTAssertEqual(phone.engine.pumpedSyncs, 1)
    }

    // MARK: - When it is tried again

    /// The words count down to a moment the board holds, set as the pump arms itself and gone while it asks.
    func testTheBoardSaysWhenTheNextTryIs() async throws {
        let phone = phone(pumps: true, ladder: [40])
        await phone.engine.start()
        await phone.fake.trouble(SyncTrouble(.other, "Something"))
        let before = Date()
        await phone.engine.syncNow(reason: "a test")
        await until("armed") { phone.board.nextTry != nil }
        XCTAssertEqual(try XCTUnwrap(phone.board.nextTry).timeIntervalSince(before), 40, accuracy: 15)
        try await phone.engine.actions.syncNow()
        await until("all is well") { phone.board.status?.lastError == nil }
        await until("nothing is announced") { phone.board.nextTry == nil }
    }

    /// An ordinary change waiting its second is no trouble, and nothing counts down to it.
    func testAChangeWaitingItsTurnAnnouncesNothing() async throws {
        let phone = phone(pumps: true, ladder: [60])
        await phone.engine.start()
        phone.context.insert(TaskItem(title: "Buy milk"))
        try phone.context.save()
        await until("it waits") { phone.board.status?.waiting == 1 }
        await phone.engine.settle()
        XCTAssertNil(phone.board.nextTry)
    }

    /// Seen again, a wait of minutes armed behind other apps becomes the short one.
    func testAWaitArmedBehindOtherAppsIsMeasuredAgainInFront() async throws {
        let phone = phone(pumps: true, ladder: [300], inFront: false)
        await phone.engine.start()
        await phone.fake.setNetwork(up: false)
        let sync = Task { await phone.engine.syncNow(reason: "a test") }
        for _ in 0..<2 {
            await until("the wait between two tries") { phone.clock.untilNext == 1 }
            phone.clock.advance(by: 1)
        }
        _ = await sync.value
        await until("armed") { phone.board.nextTry != nil }
        await until("the long one is counted") { phone.clock.untilNext == 300 } // a moment after it is announced
        XCTAssertGreaterThan(try XCTUnwrap(phone.board.nextTry).timeIntervalSinceNow, 200)
        phone.place.inFront(true)
        phone.engine.seenChanged()
        XCTAssertLessThanOrEqual(try XCTUnwrap(phone.board.nextTry).timeIntervalSinceNow, 30)
        await until("the short one is counted") { phone.clock.untilNext == 30 }
    }

    /// The VPN of 2026-12-30, up and carrying nothing: after a minute of asking in vain the page names it, and the first answer
    /// takes the line away. The hours in between two looks at the phone are no asking.
    func testAMinuteWithoutAnAnswerOverAVPNNamesIt() async throws {
        let phone = phone()
        await phone.engine.start()
        func note() -> String? { SyncWords.tunnelNote(trouble: phone.board.status?.trouble, unanswered: phone.board.unanswered, hasTunnel: true, isOnline: true) }
        /// One sync in which nothing answers: two silent tries.
        func silence(_ each: [TimeInterval]) async {
            await phone.fake.hang()
            let sync = Task { await phone.engine.syncNow(reason: "a test") }
            for (index, seconds) in each.enumerated() {
                await untilItHangs(phone, for: seconds)
                if index + 1 < each.count { await phone.fake.hang() }
                phone.clock.advance(by: seconds)
            }
            _ = await sync.value
            await phone.engine.settle()
        }
        await silence([15, 15])
        XCTAssertEqual(phone.board.unanswered, 30)
        XCTAssertNil(note(), "half a minute may be anything")
        phone.clock.standStill(for: 7200)
        await silence([15, 60])
        XCTAssertEqual(phone.board.unanswered, 30 + 45 + 75, "of two hours in a pocket no more than a wait is counted")
        XCTAssertEqual(note(), SyncWords.tunnelNote)
        let answer = await phone.engine.syncNow(reason: "a test")
        XCTAssertEqual(answer, .done)
        await phone.engine.settle()
        XCTAssertEqual(phone.board.unanswered, 0)
        XCTAssertNil(note())
    }

    // MARK: - Awake

    /// iPhone: the system's half minute is asked for from the start on, for as long as the engine is at work and no longer.
    func testThePhoneIsKeptAwakeWhileTheEngineIsAtWork() async throws {
        var asked = 0, given = 0
        let awake = SyncAwake { _ in asked += 1; return { given += 1 } }
        let phone = phone(isOpen: false, pumps: true, awake: awake)
        phone.engine.begin()
        await until("held while it starts: a push may have launched the app") { awake.isHeld }
        await phone.road.open()
        _ = await phone.engine.begin().value
        await until("given back") { !awake.isHeld }
        XCTAssertEqual(asked, given)
        // A change, and the person looks away in the same second.
        phone.context.insert(TaskItem(title: "Buy milk"))
        try phone.context.save()
        await until("held for the sync that is a moment away") { awake.isHeld && phone.clock.untilNext == 1 }
        phone.clock.advance(by: 1)
        await until("it is in iCloud") { await self.cloud.records().contains { $0.record.key.type == "TaskItem" } }
        await until("given back") { !awake.isHeld && phone.board.status?.waiting == 0 }
        XCTAssertEqual(asked, given)
    }

    /// The engine begins in the app's `init`, where there is no `UIApplication` to ask: nobody answers, and it is asked again as
    /// soon as the app's delegate says that there is one. Never before.
    func testTheSystemIsAskedAgainOnceThereIsAnApplication() throws {
        var isThere = false
        let awake = SyncAwake { _ in
            guard isThere else { return nil }
            return {}
        }
        awake.set(true)
        XCTAssertFalse(awake.isHeld)
        isThere = true
        awake.set(true)
        XCTAssertTrue(awake.isHeld)
        awake.set(false)
        XCTAssertFalse(awake.isHeld)
        // The app's own (read in the source: hosted tests leave the system alone).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let own = try? String(contentsOf: root.appending(path: "HITList/Services/SyncEngine/SyncAwake.swift"), encoding: .utf8),
              let app = try? String(contentsOf: root.appending(path: "HITList/Services/Sync/SyncAppDelegate.swift"), encoding: .utf8)
        else { throw XCTSkip("the sources are out of this process's reach") }
        let asks = try XCTUnwrap(own.range(of: "UIApplication.shared.beginBackgroundTask"))
        XCTAssertTrue(own[..<asks.lowerBound].contains("guard hasLaunched else { return nil }"))
        let launch = try XCTUnwrap(app.range(of: "didFinishLaunchingWithOptions")), says = try XCTUnwrap(app.range(of: "SyncAwake.launched()"))
        XCTAssertLessThan(launch.lowerBound, says.lowerBound)
        XCTAssertEqual(app.components(separatedBy: "SyncAwake.launched()").count, 2, "in one place alone")
    }

    #if os(iOS)
    /// On an iPhone the system gives the time and takes it back.
    func testTheSystemGivesTheTimeAndTakesItBack() {
        SyncAwake.launched()
        let awake = SyncAwake.system(isTesting: false)
        awake.set(true)
        XCTAssertTrue(awake.isHeld)
        awake.set(false)
        XCTAssertFalse(awake.isHeld)
    }
    #endif

    func testTimeThatRanOutIsNotAskedForAgainInTheSameStretch() {
        var over: (@MainActor () -> Void)?
        var asked = 0, given = 0
        let awake = SyncAwake { over = $0; asked += 1; return { given += 1 } }
        awake.set(true)
        awake.set(true)
        XCTAssertEqual(asked, 1)
        over?() // the system's time is up
        XCTAssertEqual(given, 1, "given back at once: iOS ends an app that does not")
        awake.set(true)
        XCTAssertEqual(asked, 1)
        awake.set(false)
        awake.set(true)
        XCTAssertEqual(asked, 2, "the next stretch of work asks again")
        // A system that gives none.
        let none = SyncAwake { _ in nil }
        none.set(true)
        XCTAssertFalse(none.isHeld)
        none.set(false)
    }

    // MARK: - The log

    func testTheLogTellsTheCause() {
        let trouble = SyncTrouble(.network, "Can't reach iCloud", detail: "networkFailure ← NSURLErrorDomain -1005", retryAfter: 3)
        let front = SyncSurroundings(isReachable: true, path: "wifi+other", isInFront: true)
        var one = SyncTry(work: .fetch, ending: .failed, trouble: trouble, number: 1, of: 3, took: 6.12, wasAnswered: false,
                          before: front, after: front, next: 3, unanswered: 6.12)
        XCTAssertEqual(SyncTryWords.line(one), "Fetch failed after 6.1 s, try 1 of 3, again in 3.0 s: networkFailure ← NSURLErrorDomain -1005")
        XCTAssertEqual(SyncTryWords.level(one), .notice)
        XCTAssertEqual(SyncTryWords.fields(one, hasTunnel: true),
                       ["try": "1 of 3", "took": "6.1 s", "path": "wifi+other (tunnel)", "app": "in front", "kind": "network",
                        "error": "networkFailure ← NSURLErrorDomain -1005", "retryAfter": "3.0 s", "answered": "nothing", "unanswered": "6.1 s"])
        one.ending = .silent
        one.next = nil
        one.took = 15
        one.after = SyncSurroundings(isReachable: false, path: "", isInFront: false)
        XCTAssertEqual(SyncTryWords.line(one), "Fetch given up, no answer in 15 s, try 1 of 3")
        XCTAssertEqual(SyncTryWords.level(one), .error)
        XCTAssertEqual(SyncTryWords.fields(one, hasTunnel: false)["path"], "wifi+other → none")
        XCTAssertEqual(SyncTryWords.fields(one, hasTunnel: false)["app"], "left meanwhile")
        XCTAssertNil(SyncTryWords.fields(one, hasTunnel: false)["error"], "nothing failed: nothing was heard")
        one.ending = .stoodStill
        one.next = 0
        XCTAssertEqual(SyncTryWords.line(one), "Fetch from before the app stood still given up, try 1 of 3, again now")
        one.work = .send
        one.ending = .dropped(.path)
        XCTAssertEqual(SyncTryWords.line(one), "Send given up after 15 s: the network path changed, try 1 of 3, again now")
        one.ending = .done
        one.number = 2
        one.took = 0.42
        XCTAssertEqual(SyncTryWords.line(one), "Send went through on try 2, in 0.42 s")
        XCTAssertEqual(SyncTryWords.level(one), .info)
    }

    /// The lines reach the sync log with their fields, in the order things happened.
    func testATryReachesTheBoardsLogWithItsFields() async throws {
        let phone = phone()
        var logged: [(String, SyncLogEntry.Level, [String: String])] = []
        phone.board.onLog = { logged.append(($0, $1, $2)) }
        await phone.engine.start()
        await phone.fake.trouble(SyncTrouble(.other, "Something", detail: "badDatabase"))
        await phone.engine.syncNow(reason: "a test")
        await phone.engine.settle()
        let failed = try XCTUnwrap(logged.first { $0.0.hasPrefix("Fetch failed") })
        XCTAssertEqual(failed.1, .error)
        XCTAssertEqual(failed.2["error"], "badDatabase")
        XCTAssertEqual(failed.2["path"], "wifi")
        XCTAssertTrue(logged.contains { $0.0 == "Sync after a test stopped: Something (badDatabase)" }, "\(logged.map(\.0))")
    }

    // MARK: - From the moment the store is open

    /// "Marks show: Local only: syncs on HITList's own engine, not SwiftData's mirror" stood in the log at each of twenty
    /// launches: the store was open, and the engine not yet made.
    func testBetweenTheStoreAndTheEngineTheMarksAreTheEnginesOwn() throws {
        let board = SyncEngineBoard()
        board.opened(for: .own)
        XCTAssertEqual(board.engine, .own)
        XCTAssertNil(board.status)
        let marks = SyncEngineMarks.state(status: board.status, account: nil, isOnline: true, errorSince: nil, now: Date())
        XCTAssertEqual(marks.summary(), "Checking with iCloud…")
        // Through the monitor itself, as the app does it.
        let shared = SyncEngineBoard.shared
        defer { shared.launched(.mirror, actions: nil) }
        shared.opened(for: .own)
        guard CloudSyncMonitor.shared.rawAccountStatus != .noAccount, CloudSyncMonitor.shared.rawAccountStatus != .restricted else {
            throw XCTSkip("this Mac has no usable iCloud account")
        }
        XCTAssertEqual(CloudSyncMonitor.shared.statusWords(), "Checking with iCloud…")
        XCTAssertFalse(ModelContainerFactory.localOnlyReason.contains("engine"), "and nothing there is a person's to read either")
    }
}

/// `FakeTransport` whose start waits for the test: an engine that takes its time to start.
actor SlowStart: SyncTransport {
    nonisolated let fake: FakeTransport
    private var isOpen: Bool
    private var waiting: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiting != nil }

    init(_ fake: FakeTransport, isOpen: Bool) {
        self.fake = fake
        self.isOpen = isOpen
    }

    func open() {
        isOpen = true
        waiting?.resume()
        waiting = nil
    }

    func start(delegate: any SyncTransportDelegate) async {
        if !isOpen { await withCheckedContinuation { waiting = $0 } }
        await fake.start(delegate: delegate)
    }
    func stop() async { await fake.stop() }
    func pending() async -> [PendingChange] { await fake.pending() }
    func add(_ changes: [PendingChange]) async { await fake.add(changes) }
    func remove(_ changes: [PendingChange]) async { await fake.remove(changes) }
    func fetch() async throws { try await fake.fetch() }
    func send() async throws { try await fake.send() }
    func reset() async { await fake.reset() }
    func giveUp(_ work: SyncWork) async { await fake.giveUp(work) }
}
