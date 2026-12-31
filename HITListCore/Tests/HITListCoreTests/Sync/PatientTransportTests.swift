import XCTest
@testable import HITListCore

/// Round 45, brief 240: a dropped connection heals itself (`PatientTransport`; `dev/SYNC-ENGINE.md` T15 to T18). A device
/// and a pretend iCloud, on a clock these tests move by hand: a minute of silence takes no time.
final class PatientTransportTests: XCTestCase {
    /// What the road above said of its tries, and what the app says stands round them.
    final class Around: @unchecked Sendable {
        private let lock = NSLock()
        private var _tries: [SyncTry] = []
        private var _now = SyncSurroundings(isReachable: true, path: "wifi", isInFront: true)
        var tries: [SyncTry] { lock.withLock { _tries } }
        func heard(_ one: SyncTry) { lock.withLock { _tries.append(one) } }
        var now: SyncSurroundings {
            get { lock.withLock { _now } }
            set { lock.withLock { _now = newValue } }
        }
        var endings: [String] { tries.map { "\($0.work.rawValue) \($0.number) of \($0.of): \($0.ending)" + ($0.next.map { ", again in \(Int($0))" } ?? "") } }
    }

    struct Phone {
        let cloud: FakeCloud
        let road: FakeTransport
        let patient: PatientTransport
        let core: SyncCore
        let store: MemoryLocalStore
        let ledger: MemoryLedger
        let host = TestHost()
        let clock: ManualSyncClock
        let around: Around

        /// Whether a request hangs whose patience is being counted (`seconds` to go). The clock is asked first: whoever an
        /// `advance` wakes is off it in the same breath, while "it hangs" stays true of the last request until that one has been
        /// given up. The other way round the two answers may be of two requests, and a clock moved on then runs ahead of the
        /// one whose patience has just begun: its time never comes (2026-12-31, on GitHub's slow iPhone).
        func hangs(for seconds: TimeInterval? = nil) async -> Bool {
            guard clock.asleep > 0, seconds == nil || clock.untilNext == seconds else { return false }
            return await road.isHanging
        }

        init(_ records: [SyncRecord] = [], cloud: FakeCloud = FakeCloud(), store: MemoryLocalStore? = nil, ledger: MemoryLedger? = nil,
             options: FakeTransport.Options = .init(), patience: PatientTransport.Patience = .standard, clock: ManualSyncClock = ManualSyncClock(),
             around: Around = Around()) {
            self.cloud = cloud
            self.clock = clock
            self.around = around
            self.store = store ?? MemoryLocalStore(records)
            self.ledger = ledger ?? MemoryLedger()
            road = FakeTransport(cloud: cloud, device: "Phone", state: self.ledger, options: options)
            patient = PatientTransport(road: road, patience: patience, clock: clock, surroundings: { around.now }, report: { around.heard($0) })
            core = SyncCore(store: self.store, ledger: self.ledger, transport: patient, host: host, clock: { epoch }, log: { _ in })
        }

        /// Started, with a first sync behind it.
        func ready() async throws -> Phone {
            await core.start()
            try await core.syncNow()
            return self
        }

        /// Whether the person was ever told of trouble.
        var troubles: [String] { host.statuses.compactMap(\.lastError) }
    }

    private func network(_ retryAfter: TimeInterval? = nil) -> SyncTrouble {
        SyncTrouble(.network, SyncTrouble.unreachableWords, detail: "networkFailure ← NSURLErrorDomain -1005", retryAfter: retryAfter)
    }

    private let profileKey = SyncKey(type: "Profile", name: "profile")
    /// The person's picture, a file beside its record: the one thing HITList sends that is large (200 KB at the most).
    private func picture(bytes: Int) -> SyncRecord {
        SyncSchema.filled(SyncRecord(key: profileKey, fields: ["createdAt": at(0), "updatedAt": at(1), "avatarUpdatedAt": at(1),
                                                              "avatarData": .data(Data(repeating: 7, count: bytes))]))
    }

    /// Another device's task, waiting in iCloud.
    private func fromElsewhere(_ cloud: FakeCloud, _ name: String) async {
        await cloud.poke(taskKey(name), task(name, "Made elsewhere").fields.mapValues { Optional($0) })
    }

    // MARK: - Tried again inside the same sync

    /// The Mac's blip of 2026-12-30: a connection that had silently died, error 4 with `CKRetryAfter` 3, and the next request
    /// goes through. The same sync asks again after those three seconds, and nobody hears of it.
    func testADroppedConnectionIsTriedAgainAfterTheTimeICloudNamesAndNobodyHears() async throws {
        let phone = try await Phone().ready()
        await fromElsewhere(phone.cloud, "a")
        await phone.road.trouble(network(3))
        let sync = Task { try await phone.core.syncNow() }
        await until { phone.clock.untilNext == 3 }
        phone.clock.advance(by: 2.9)
        for _ in 0..<50 { await Task.yield() }
        let early = await phone.store.record(taskKey("a"))
        XCTAssertNil(early, "not before iCloud's time")
        phone.clock.advance(by: 0.2)
        try await sync.value
        let here = await phone.store.record(taskKey("a"))
        XCTAssertNotNil(here)
        XCTAssertEqual(phone.troubles, [], "the person and the brain heard nothing")
        XCTAssertEqual(phone.around.endings, ["fetch 1 of 3: failed, again in 3", "fetch 2 of 3: done"])
    }

    func testAfterThreeTriesTheBrainHearsAndSaysWhatKindOfTroubleItIs() async throws {
        let phone = try await Phone().ready()
        await phone.road.trouble(network(), times: 9)
        let sync = Task { try await phone.core.syncNow() }
        for _ in 0..<2 {
            await until { phone.clock.untilNext == 1 }
            XCTAssertEqual(phone.troubles, [])
            phone.clock.advance(by: 1)
        }
        let answer = await sync.result
        XCTAssertThrowsError(try answer.get()) { XCTAssertEqual(($0 as? SyncTrouble)?.kind ?? ($0 as? SyncTroubled)?.trouble?.kind, .network) }
        let status = await phone.core.status
        XCTAssertEqual(status.trouble?.kind, .network)
        XCTAssertEqual(status.lastError, "Can't reach iCloud", "for a person: no code, no domain")
        XCTAssertEqual(phone.around.tries.filter { $0.work == .fetch }.map(\.number), [1, 2, 3])
        XCTAssertNil(phone.around.tries.last { $0.work == .fetch }?.next)
    }

    /// A fetch that failed for good for this sync does not keep what waits here: it goes, once.
    func testWhatWaitsHereGoesAlthoughNothingCouldBeFetched() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(task("mine", "Made here"))
        await phone.core.localChanged([taskKey("mine")])
        await phone.road.trouble(network(), times: 3)
        let sync = Task { try await phone.core.syncNow() }
        for _ in 0..<2 {
            await until { phone.clock.untilNext == 1 }
            phone.clock.advance(by: 1)
        }
        let answer = await sync.result
        XCTAssertThrowsError(try answer.get(), "the sync says that iCloud was not heard")
        let there = await phone.cloud.record(taskKey("mine"))
        XCTAssertNotNil(there, "and the task is in iCloud all the same")
        let status = await phone.core.status
        XCTAssertEqual(status.waiting, 0)
        XCTAssertFalse(status.isSynced, "nothing was fetched: never a filled bolt")
    }

    /// Section 7: before the first whole fetch nothing is sent, whatever waits; and while iCloud limits us nothing is asked.
    func testNothingGoesWithoutAFetchBeforeTheFirstOrAgainstALimit() async throws {
        let phone = Phone([task("mine", "Made here")])
        await phone.core.start()
        await phone.road.trouble(network(), times: 3)
        let sync = Task { try await phone.core.syncNow() }
        for _ in 0..<2 {
            await until { phone.clock.untilNext == 1 }
            phone.clock.advance(by: 1)
        }
        _ = await sync.result
        let early = await phone.cloud.records()
        XCTAssertEqual(early.count, 0, "iCloud may hold it already: not before a whole fetch")
        try await phone.core.syncNow()
        await phone.store.put(task("more", "Made later"))
        await phone.core.localChanged([taskKey("more")])
        await phone.road.trouble(SyncTrouble(.limited, "iCloud is busy", retryAfter: 40))
        let limited = await Task { try await phone.core.syncNow() }.result
        XCTAssertThrowsError(try limited.get())
        let there = await phone.cloud.record(taskKey("more"))
        XCTAssertNil(there, "iCloud asked to be left alone")
    }

    func testWithoutAPathThereIsOneTry() async throws {
        let phone = try await Phone().ready()
        phone.around.now.isReachable = false
        await phone.road.setNetwork(up: false)
        let answer = await Task { try await phone.core.syncNow() }.result
        XCTAssertThrowsError(try answer.get())
        XCTAssertEqual(phone.around.tries.map(\.number), [1], "the path's return is what to wait for")
    }

    /// The account, or something nobody knows: another try in the next second would only fail again.
    func testTroubleThatDoesNotPassIsToldAtOnce() async throws {
        for kind in [SyncTrouble.Kind.account, .other] {
            let phone = try await Phone().ready()
            await phone.road.trouble(SyncTrouble(kind, "Something"))
            _ = await Task { try await phone.core.syncNow() }.result
            XCTAssertEqual(phone.around.tries.filter { $0.work == .fetch }.count, 1, "\(kind)")
            let status = await phone.core.status
            XCTAssertEqual(status.trouble?.kind, kind)
        }
    }

    /// Behind other apps, with the trouble told and nothing new heard, a sync is one request again, as it was; a push says the
    /// network may live, and it has its three.
    func testBehindOtherAppsATroubledSyncIsAsSparingAsBefore() async throws {
        let phone = try await Phone().ready()
        phone.around.now.isInFront = false
        await phone.road.setNetwork(up: false)
        let first = Task { try await phone.core.syncNow() }
        for _ in 0..<2 {
            await until { phone.clock.untilNext == 1 }
            phone.clock.advance(by: 1)
        }
        _ = await first.result
        XCTAssertEqual(phone.around.tries.count, 3, "the first trouble has its tries, seen or not")
        _ = await Task { try await phone.core.syncNow() }.result
        XCTAssertEqual(phone.around.tries.count, 4, "then one")
        await phone.patient.sign(.push)
        let third = Task { try await phone.core.syncNow() }
        await until { phone.clock.untilNext == 1 }
        await phone.road.setNetwork(up: true)
        phone.clock.advance(by: 1)
        try await third.value
        let status = await phone.core.status
        XCTAssertNil(status.lastError)
    }

    // MARK: - iCloud asks to be left alone

    func testALimitIsKeptWhoeverAsks() async throws {
        let phone = try await Phone().ready()
        await fromElsewhere(phone.cloud, "a")
        await phone.road.trouble(SyncTrouble(.limited, "iCloud is busy", detail: "requestRateLimited", retryAfter: 40))
        _ = await Task { try await phone.core.syncNow() }.result
        let asked = await phone.road.deliveredCount
        phone.clock.advance(by: 10)
        for sign in SyncSign.allCases { await phone.patient.sign(sign) }
        let again = await Task { try await phone.core.syncNow() }.result
        XCTAssertThrowsError(try again.get())
        let askedSince = await phone.road.deliveredCount
        XCTAssertEqual(askedSince, asked, "iCloud was not asked: 30 s are left")
        let status = await phone.core.status
        XCTAssertEqual(status.trouble?.retryAfter, 30, "and the status says how long")
        phone.clock.advance(by: 30)
        try await phone.core.syncNow()
        let here = await phone.store.record(taskKey("a"))
        XCTAssertNotNil(here)
    }

    /// A few seconds are waited out inside the sync, and no sign shortens them.
    func testAShortLimitIsWaitedOutInsideTheSync() async throws {
        let phone = try await Phone().ready()
        await phone.road.trouble(SyncTrouble(.limited, "iCloud is busy", retryAfter: 4))
        let sync = Task { try await phone.core.syncNow() }
        await until { phone.clock.untilNext == 4 }
        for sign in SyncSign.allCases { await phone.patient.sign(sign) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(phone.clock.untilNext, 4, "still waiting")
        phone.clock.advance(by: 4)
        try await sync.value
        XCTAssertEqual(phone.troubles, [])
    }

    // MARK: - A try always ends

    /// The VPN that was up and carried nothing: a request that neither fails nor ends. Fifteen seconds, not sixty.
    func testASilentTryIsGivenUpAfterFifteenSecondsAndAnotherBegins() async throws {
        let phone = try await Phone().ready()
        await fromElsewhere(phone.cloud, "a")
        await phone.road.hang()
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs(for: 15) }
        phone.clock.advance(by: 14)
        for _ in 0..<50 { await Task.yield() }
        let still = await phone.road.isHanging
        XCTAssertTrue(still)
        phone.clock.advance(by: 1)
        try await sync.value
        let here = await phone.store.record(taskKey("a"))
        XCTAssertNotNil(here)
        XCTAssertEqual(phone.around.endings, ["fetch 1 of 3: silent, again in 0", "fetch 2 of 3: done"])
        XCTAssertEqual(phone.troubles, [])
    }

    /// Nothing answers at all: the sync ends all the same, after two silent tries, and the next asks again.
    func testASyncEndsHoweverSilentICloudIs() async throws {
        let phone = try await Phone().ready()
        await phone.road.hang()
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        await phone.road.hang()
        phone.clock.advance(by: 15)
        await until { phone.around.tries.count == 1 }
        await until { await phone.hangs() }
        phone.clock.advance(by: 15)
        let answer = await sync.result
        XCTAssertThrowsError(try answer.get())
        let status = await phone.core.status
        XCTAssertEqual(status.state, .idle, "never left at \"fetching\"")
        XCTAssertEqual(status.trouble?.kind, .network)
        XCTAssertEqual(phone.around.tries.last?.unanswered, 30, "how long was waited for nothing, for the words about a VPN")
        try await phone.core.syncNow()
        let after = await phone.core.status
        XCTAssertNil(after.lastError)
    }

    /// A tunnel may refuse at once instead of swallowing everything: the time without an answer is then in the waits between the
    /// tries. They count, the hours in a pocket do not, and an answer or another path begins afresh.
    func testTheTimeAskedInVainCountsTheWaitsAndNotTheHoursAway() async throws {
        let phone = try await Phone().ready()
        func fail() async {
            await phone.road.trouble(network(), times: 3)
            let sync = Task { try await phone.core.syncNow() }
            for _ in 0..<2 {
                await until { phone.clock.untilNext == 1 }
                phone.clock.advance(by: 1)
            }
            _ = await sync.result
        }
        var asked: TimeInterval { phone.around.tries.last?.unanswered ?? 0 }
        await fail()
        XCTAssertEqual(asked, 2)
        for wait in [30.0, 30] { // the pump's, in front
            phone.clock.advance(by: wait)
            await fail()
        }
        XCTAssertEqual(asked, 66, "a minute has gone by, and nothing was ever answered")
        phone.clock.standStill(for: 7200)
        await fail()
        XCTAssertEqual(asked, 66 + 45 + 2, "not the two hours in between")
        await phone.patient.sign(.path)
        await fail()
        XCTAssertEqual(asked, 2, "over another path nothing is known yet")
        try await phone.core.syncNow()
        await fail()
        XCTAssertEqual(asked, 2, "and an answer ends it")
    }

    /// Every fourth silent try in a row may take a minute: a network on which iCloud's first answer takes twenty seconds
    /// still syncs.
    func testANetworkSlowerThanFifteenSecondsStillGetsThere() async throws {
        let phone = try await Phone().ready()
        await fromElsewhere(phone.cloud, "a")
        var syncs = 0
        while await phone.store.record(taskKey("a")) == nil, syncs < 6 {
            syncs += 1
            let sync = Task { try await phone.core.syncNow() }
            let over = Flag()
            Task { _ = await sync.result; over.set() }
            while !over.isSet {
                // Every request is answered after twenty seconds, never sooner.
                await phone.road.hang()
                await until { await phone.road.isHanging || over.isSet }
                if over.isSet { break }
                let tries = phone.around.tries.count
                await until { phone.clock.asleep > 0 }
                phone.clock.advance(by: 15)
                for _ in 0..<200 { await Task.yield() }
                guard phone.around.tries.count == tries else { continue }
                phone.clock.advance(by: 5)
                await phone.road.letGo()
                await until { over.isSet || phone.around.tries.count > tries }
            }
        }
        let here = await phone.store.record(taskKey("a"))
        XCTAssertNotNil(here, "after \(syncs) syncs: \(phone.around.endings)")
        XCTAssertLessThanOrEqual(syncs, 3)
    }

    /// A large first fetch shows signs of life all the time, and one page may take far longer than fifteen seconds.
    func testAFetchThatIsReceivingIsLeftAlone() async throws {
        let cloud = FakeCloud()
        for n in 0..<9 { await fromElsewhere(cloud, "t\(n)") }
        let phone = Phone(cloud: cloud, options: .init(fetchPageSize: 3))
        await phone.core.start()
        await phone.road.hang(after: 1)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        let first = try await phone.store.records().count
        XCTAssertGreaterThan(first, 0, "setup: a page has arrived")
        phone.clock.advance(by: 50)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(phone.around.tries.count, 0, "still receiving, as far as anyone can tell")
        await phone.road.letGo()
        try await sync.value
        let all = try await phone.store.records().count
        XCTAssertEqual(all, 9)
    }

    /// One that has truly stopped in the middle is given up too, and what had arrived is not asked for again.
    func testAFetchThatStopsInTheMiddleGoesOnWhereItWas() async throws {
        let cloud = FakeCloud()
        for n in 0..<9 { await fromElsewhere(cloud, "t\(n)") }
        let phone = Phone(cloud: cloud, options: .init(fetchPageSize: 3))
        await phone.core.start()
        await phone.road.hang(after: 2)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        phone.clock.advance(by: 75)
        try await sync.value
        let all = try await phone.store.records().count
        XCTAssertEqual(all, 9)
        XCTAssertEqual(phone.troubles, [])
        let first = await phone.core.status.firstFetchDone
        XCTAssertTrue(first)
    }

    /// Syncs again and again over a slow line (`FakeTransport.take`) until `isDone`, ten times at the most: how often it took.
    /// Nobody gives anything up but the patience under test, and `sign`, which comes every five seconds.
    private func syncs(_ phone: Phone, sign: SyncSign? = nil, until isDone: () async -> Bool) async -> Int {
        for count in 1...10 {
            let over = Flag()
            let sync = Task {
                _ = await Task { try await phone.core.syncNow() }.result
                over.set()
            }
            while true {
                // A request on its way and the patience with it: two sleep.
                await until { phone.clock.asleep == 2 || over.isSet }
                guard !over.isSet, let next = phone.clock.untilNext else { break }
                phone.clock.advance(by: sign == nil ? next : min(5, next))
                if let sign { await phone.patient.sign(sign) }
            }
            await sync.value
            if await isDone() { return count }
        }
        return .max
    }

    /// Nothing is heard of a send until all it carries has arrived. A picture of 200 KB on a line of 4 KB a second is on its way
    /// for fifty seconds: one that is given up after fifteen never arrives, however often it is tried.
    func testASendHasTheTimeWhatItCarriesNeeds() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(picture(bytes: 200_000))
        await phone.core.localChanged([profileKey])
        await phone.road.hang(after: 1) // the fetch goes through
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        phone.clock.advance(by: 50)
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(phone.around.tries.count, 0, "on its way")
        await phone.road.letGo()
        try await sync.value
        let there = await phone.cloud.record(profileKey)
        XCTAssertNotNil(there)
        XCTAssertEqual(phone.troubles, [])
    }

    /// The same on a line slower than any that was thought of: what was given up once has twice the time when it is tried again.
    func testALineSlowerThanThoughtGetsTwiceTheTime() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(picture(bytes: 200_000))
        await phone.core.localChanged([profileKey])
        await phone.road.take(150, for: .send, on: phone.clock)
        let count = await syncs(phone) { await phone.cloud.record(profileKey) != nil }
        XCTAssertLessThanOrEqual(count, 2, "\(phone.around.endings)")
    }

    /// What carries little is given up as soon as anything else: a dead tunnel costs a task's send no more than a fetch.
    func testASendOfATaskWaitsNoLongerThanAFetch() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(task("mine", "Made here"))
        await phone.core.localChanged([taskKey("mine")])
        await phone.road.hang(after: 1)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        XCTAssertLessThanOrEqual(try XCTUnwrap(phone.clock.untilNext), 15.5)
        phone.clock.advance(by: 16)
        try await sync.value
        let there = await phone.cloud.record(taskKey("mine"))
        XCTAssertNotNil(there)
    }

    /// A page that is longer on its way than the patience between two of them arrives with the try after.
    func testAPageLongerOnItsWayThanPatienceArrives() async throws {
        let cloud = FakeCloud()
        for n in 0..<9 { await fromElsewhere(cloud, "t\(n)") }
        let phone = Phone(cloud: cloud, options: .init(fetchPageSize: 3))
        await phone.core.start()
        await phone.road.take(110, for: .fetch, on: phone.clock)
        let count = await syncs(phone) { ((try? await phone.store.records().count) ?? 0) == 9 }
        XCTAssertEqual(count, 1, "\(phone.around.endings)")
        XCTAssertEqual(phone.around.tries.first?.ending, .silent, "once cut off, and then given its time for every page that follows")
        XCTAssertEqual(phone.around.tries.count, 2)
    }

    /// The first fetch of a large list on a slow line, cut off once in the middle of a page (the app put away, a tunnel). Which
    /// zones changed is known by then, so nothing is heard in the next fetch before that page is there (`CloudKitTransport`,
    /// `zoneWasOwed`): it has a page's time all the same, now and then, or a device on such a line never gets any further.
    func testAFetchCutOffInTheMiddleOfAPageGetsThereOnASlowLine() async throws {
        for seconds in [40.0, 70, 110] {
            let clock = ManualSyncClock(), tries = Around()
            let road = PagedRoad(pages: 6, each: seconds, clock: clock)
            let patient = PatientTransport(road: road, clock: clock, report: { tries.heard($0) })
            await patient.start(delegate: SlowBrain(isQuick: true))
            func sync(standsStillAfter still: TimeInterval? = nil) async {
                let over = Flag()
                Task { _ = await Task { try await patient.fetch() }.result; over.set() }
                var still = still
                while true {
                    await until { clock.asleep == 2 || over.isSet }
                    guard !over.isSet, let next = clock.untilNext else { return }
                    if let after = still { // away for ten minutes, in the middle of a page
                        clock.advance(by: after)
                        clock.standStill(for: 600)
                        await road.cutOff()
                        still = nil
                    } else {
                        clock.advance(by: max(0, next))
                    }
                }
            }
            await sync(standsStillAfter: seconds + 5)
            var syncs = 1
            while await !road.isDone, syncs < 12 {
                await sync()
                syncs += 1
            }
            let isDone = await road.isDone, arrived = await road.arrived
            XCTAssertTrue(isDone, "a page takes \(seconds) s: \(arrived) of 6 pages after \(syncs) syncs, \(tries.endings.suffix(8))")
        }
    }

    /// The app's own relay answers every few seconds, and pushes come. That the network lives is no news to a fetch iCloud has
    /// answered in: a page that takes forty seconds is not cut off for it, or it would never arrive. Another path is news, and
    /// yet one that comes and goes all the time does not keep a page of twenty-five seconds away.
    func testSignsThatTheNetworkLivesLeaveAFetchICloudHasAnsweredIn() async throws {
        for (sign, needs) in [(SyncSign.answer, 40.0), (.push, 40), (.unlocked, 40), (.path, 25)] {
            let cloud = FakeCloud()
            for n in 0..<9 { await fromElsewhere(cloud, "t\(n)") }
            let phone = Phone(cloud: cloud, options: .init(fetchPageSize: 3))
            await phone.core.start()
            await phone.road.take(needs, for: .fetch, on: phone.clock)
            let count = await syncs(phone, sign: sign) { ((try? await phone.store.records().count) ?? 0) == 9 }
            XCTAssertLessThanOrEqual(count, 2, "\(sign), every five seconds: \(phone.around.endings)")
        }
        // What was under way over the old path is given up after ten seconds.
        let cloud = FakeCloud()
        for n in 0..<9 { await fromElsewhere(cloud, "t\(n)") }
        let phone = Phone(cloud: cloud, options: .init(fetchPageSize: 3))
        await phone.core.start()
        await phone.road.hang(after: 1)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        phone.clock.advance(by: 12)
        await phone.patient.sign(.path)
        try await sync.value
        XCTAssertEqual(phone.around.tries.first?.ending, .dropped(.path))
        let all = try await phone.store.records().count
        XCTAssertEqual(all, 9)
    }

    /// The brain at work is not iCloud silent: nothing is given up in the middle of an event (T1).
    func testNothingIsGivenUpWhileTheBrainIsAtWork() async throws {
        let cloud = FakeCloud()
        await fromElsewhere(cloud, "a")
        let clock = ManualSyncClock()
        let road = FakeTransport(cloud: cloud, device: "Phone", state: MemoryLedger())
        let patient = PatientTransport(road: road, clock: clock)
        let brain = SlowBrain()
        await patient.start(delegate: brain)
        let fetch = Task { try await patient.fetch() }
        await until { await brain.isAtWork && clock.asleep > 0 }
        for _ in 0..<5 {
            clock.advance(by: 100)
            for sign in SyncSign.allCases { await patient.sign(sign) }
            for _ in 0..<50 { await Task.yield() }
        }
        let given = await road.givenUp
        XCTAssertEqual(given, 0)
        await brain.finish()
        try await fetch.value
        let events = await brain.events
        XCTAssertEqual(events.last, "didFetch")
    }

    // MARK: - The app was put away in the middle of it

    /// 2026-12-30, 23:39:51: the failure of a request from eleven minutes before was told as the phone was taken out, and the
    /// bolt turned red on it. It is worth nothing: nobody hears of it, and a fresh one begins at once.
    func testAFailureFromBeforeTheSuspensionIsNotToldAndNotCounted() async throws {
        let phone = try await Phone().ready()
        await fromElsewhere(phone.cloud, "a")
        await phone.road.hang()
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        phone.clock.standStill(for: 640)
        await phone.road.letGo(failing: true)
        try await sync.value
        let here = await phone.store.record(taskKey("a"))
        XCTAssertNotNil(here)
        XCTAssertEqual(phone.troubles, [])
        XCTAssertEqual(phone.around.tries.first?.ending, .stoodStill)
        XCTAssertEqual(phone.around.tries.first?.next, 0)
    }

    /// The same with a request that says nothing at all when the app runs again (`cloudd` gone, its answer lost).
    func testARequestThatNeverReturnsAfterTheSuspensionIsGivenUpAtOnce() async throws {
        let phone = try await Phone().ready()
        await phone.road.hang()
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        phone.clock.advance(by: 640)
        try await sync.value
        XCTAssertEqual(phone.around.tries.first?.ending, .stoodStill)
        XCTAssertEqual(phone.troubles, [])
    }

    // MARK: - Signs that the network lives again

    func testASignEndsTheWaitBetweenTwoTries() async throws {
        for sign in SyncSign.allCases {
            let phone = try await Phone().ready()
            await phone.road.trouble(network(9))
            let sync = Task { try await phone.core.syncNow() }
            await until { phone.clock.untilNext == 9 }
            await phone.patient.sign(sign)
            try await sync.value
            XCTAssertEqual(phone.clock.now, 0, "\(sign): there and then")
        }
    }

    func testASignGivesUpATryThatHangsAndLeavesAYoungOneAlone() async throws {
        for sign in SyncSign.allCases {
            let phone = try await Phone().ready()
            await phone.road.hang()
            let sync = Task { try await phone.core.syncNow() }
            await until { await phone.hangs() }
            phone.clock.advance(by: 1)
            await phone.patient.sign(sign)
            let still = await phone.road.isHanging
            XCTAssertTrue(still, "\(sign): one second old, it may well be answered")
            phone.clock.advance(by: 2)
            await phone.patient.sign(sign)
            try await sync.value
            XCTAssertEqual(phone.around.tries.first?.ending, .dropped(sign))
            XCTAssertEqual(phone.troubles, [])
        }
    }

    /// Pushes every three seconds on a network whose first answer takes five: each may give up a try only after twice the
    /// time the one before had, so the answer comes. The app in front again always gives up what hangs.
    func testSignsNeverKeepASlowNetworkFromAnswering() async throws {
        for sign in [SyncSign.push, .answer, .unlocked, .path] {
            let phone = try await Phone().ready()
            await phone.road.hang()
            let sync = Task { try await phone.core.syncNow() }
            await until { await phone.hangs() }
            await phone.road.hang() // the next hangs too
            phone.clock.advance(by: 3)
            await phone.patient.sign(sign)
            await until { phone.around.tries.count == 1 }
            await until { await phone.hangs() }
            phone.clock.advance(by: 3)
            await phone.patient.sign(sign)
            let still = await phone.road.isHanging
            XCTAssertTrue(still, "\(sign): three seconds are not twice two")
            phone.clock.advance(by: 2)
            await phone.road.letGo() // answered after five
            try await sync.value
            XCTAssertEqual(phone.around.tries.map(\.ending), [.dropped(sign), .done])
        }
    }

    /// The same where the first answer takes twenty seconds and the relay answers every five: the fourth silent try has its
    /// minute, and by then a sign gives up nothing younger than that.
    func testSignsLeaveTheLongTryItsMinute() async throws {
        let phone = try await Phone().ready()
        await fromElsewhere(phone.cloud, "a")
        let over = Flag()
        let sync = Task {
            for _ in 0..<12 where await phone.store.record(taskKey("a")) == nil { _ = await Task { try await phone.core.syncNow() }.result }
            over.set()
        }
        var age = 0, rounds = 0
        await phone.road.hang()
        while !over.isSet, rounds < 400 {
            rounds += 1
            await until { await phone.hangs() || over.isSet }
            if over.isSet { break }
            let tries = phone.around.tries.count
            if age >= 20 {
                await phone.road.letGo() // answered at last
                await until { over.isSet || phone.around.tries.count > tries }
                age = 0
                continue
            }
            await phone.road.hang() // whatever follows takes as long
            phone.clock.advance(by: 5)
            age += 5
            await phone.patient.sign(.answer)
            for _ in 0..<100 { await Task.yield() }
            if phone.around.tries.count > tries { age = 0 }
        }
        await sync.value
        let here = await phone.store.record(taskKey("a"))
        XCTAssertNotNil(here, "\(rounds) rounds: \(phone.around.endings.suffix(12))")
    }

    /// A push, or the app in front again, while the app waits out a pause and is told to stop: no further try begins.
    func testStoppingInAWaitBeginsNoOtherTry() async throws {
        let phone = try await Phone().ready()
        await phone.road.trouble(network(9))
        let sync = Task { try await phone.core.syncNow() }
        await until { phone.clock.untilNext == 9 }
        let events = await phone.road.deliveredCount
        await phone.core.stop()
        let answer = await sync.result
        XCTAssertThrowsError(try answer.get()) { XCTAssertEqual(($0 as? SyncTrouble)?.kind, .ended) }
        let after = await phone.road.deliveredCount
        XCTAssertEqual(after, events)
        XCTAssertEqual(phone.around.tries.count, 1)
    }

    /// What does not count has its end too: with a sign every few seconds and nothing ever answered, the sync still ends.
    func testASyncEndsWhateverTheSigns() async throws {
        let phone = try await Phone().ready()
        let over = Flag()
        await phone.road.hang()
        let sync = Task { _ = await Task { try await phone.core.syncNow() }.result; over.set() }
        var rounds = 0
        while !over.isSet, rounds < 200 {
            rounds += 1
            await until { await phone.hangs() || over.isSet }
            await phone.road.hang()
            phone.clock.advance(by: 4)
            await phone.patient.sign(.front)
            for _ in 0..<100 { await Task.yield() }
        }
        await sync.value
        XCTAssertLessThan(rounds, 60, "\(phone.around.endings)")
        let status = await phone.core.status
        XCTAssertEqual(status.state, .idle)
    }

    // MARK: - Ends that are not told, or told wrongly

    /// A send that failed though its change had arrived: the next fetch finds it in iCloud, nothing is left to send, and the
    /// road has no end to tell. The trouble went on for good.
    func testATroubleOfASendIsOverWhenEverythingIsInICloud() async throws {
        var options = FakeTransport.Options()
        options.tellsEmptySends = false
        var patience = PatientTransport.Patience.standard
        patience.tries = 1
        let phone = try await Phone(options: options, patience: patience).ready()
        await phone.store.put(task("a", "Made here"))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.loseNextResponse()
        let first = await Task { try await phone.core.syncNow() }.result
        XCTAssertThrowsError(try first.get())
        let troubled = await phone.core.status
        XCTAssertNotNil(troubled.lastError, "setup")
        try await phone.core.syncNow()
        let status = await phone.core.status
        XCTAssertEqual(status.waiting, 0)
        XCTAssertNil(status.lastError)
        XCTAssertTrue(status.isSynced, "the bolt is filled again")
    }

    /// `willFetchChanges` "might not always occur": a fetch that throws without a word left the bolt filled and nothing armed.
    func testAFetchThatThrowsWithoutAWordIsHeard() async throws {
        var options = FakeTransport.Options()
        options.tellsWhenDown = false
        let phone = try await Phone(options: options, patience: .once).ready()
        await phone.road.setNetwork(up: false)
        _ = await Task { try await phone.core.syncNow() }.result
        let status = await phone.core.status
        XCTAssertEqual(status.trouble?.kind, .network)
        XCTAssertFalse(status.isSynced)
    }

    /// T2: with no bookmark the brain takes a fetch that ended well for the whole of what iCloud holds. A fetch that began
    /// and told no end is never one.
    func testAFetchThatToldNoEndIsNeverTakenForAGoodOne() async throws {
        let road = EndlessRoad()
        let patient = PatientTransport(road: road, patience: .once, clock: ManualSyncClock())
        let core = SyncCore(store: MemoryLocalStore([task("a", "One")]), ledger: MemoryLedger(), transport: patient, host: nil)
        await core.start()
        _ = await Task { try await core.syncNow() }.result
        let status = await core.status
        XCTAssertFalse(status.firstFetchDone)
        XCTAssertNotNil(status.lastError)
        XCTAssertEqual(status.state, .idle, "and the status does not stay at \"fetching\"")
    }

    // MARK: - Stopping, and asking twice

    /// The app quits while a request hangs. What waited to go is still on the road's list (a record asked for in that moment
    /// is answered: none would strike it off, T3), and the next launch sends it.
    func testStoppingWhileATryHangsLosesNothing() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(task("a", "Made here"))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang(after: 0)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.hangs() }
        await phone.core.stop()
        let answer = await sync.result
        XCTAssertThrowsError(try answer.get())
        let again = Phone(cloud: phone.cloud, store: phone.store, ledger: phone.ledger)
        let waiting = await FakeTransport.State(phone.ledger.loadTransportState() ?? Data())?.pending
        XCTAssertEqual(waiting, [.save(taskKey("a"))])
        await again.core.start()
        try await again.core.syncNow()
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertNotNil(there)
    }

    /// Two asks at once were two syncs at once (at 23:18 one waited sixty seconds behind the other). Now whoever asks
    /// meanwhile shares the one after.
    func testNeverTwoSyncsAtOnceAndWhoeverAsksMeanwhileSharesTheNext() async throws {
        let phone = try await Phone().ready()
        await phone.road.hang()
        let first = Task { try await phone.core.syncNow() }
        await until { await phone.road.isHanging }
        let before = await phone.road.deliveredCount
        let others = (0..<5).map { _ in Task { try await phone.core.syncNow() } }
        await until { await phone.core.askers.count == 5 }
        await fromElsewhere(phone.cloud, "late") // after the first one asked: only a later one may bring it
        await phone.road.letGo()
        try await first.value
        for other in others { try await other.value }
        let events = await phone.road.deliveredCount - before
        XCTAssertLessThanOrEqual(events, 10, "one sync more for the five of them, not five")
        let here = await phone.store.record(taskKey("late"))
        XCTAssertNotNil(here)
        await until { await phone.core.isSyncing == false }
    }

    /// Undo last import must hear iCloud first, and a send of thousands of changes takes minutes: the fetch goes beside it.
    func testAFetchDoesNotWaitForASendThatTakesLong() async throws {
        let road = ParallelRoad()
        let patient = PatientTransport(road: road, clock: ManualSyncClock())
        await patient.start(delegate: SlowBrain(isQuick: true))
        let send = Task { try await patient.send() }
        await until { await road.isSending }
        try await patient.fetch()
        let sending = await road.isSending
        XCTAssertTrue(sending)
        await road.finishSending()
        try await send.value
    }

    /// Whoever asks for a sync while the brain reads its memory waits for the start, and gets a sync.
    func testASyncAskedForWhileTheBrainStartsWaitsForTheStart() async throws {
        let ledger = SlowLedger()
        let cloud = FakeCloud()
        await fromElsewhere(cloud, "a")
        let store = MemoryLocalStore()
        let road = FakeTransport(cloud: cloud, device: "Phone", state: ledger.memory)
        let core = SyncCore(store: store, ledger: ledger, transport: PatientTransport(road: road), host: nil)
        let start = Task { await core.start() }
        await until { await ledger.isWaiting }
        let push = Task { try await core.syncNow() }
        for _ in 0..<50 { await Task.yield() }
        await ledger.open()
        await start.value
        try await push.value
        let here = await store.record(taskKey("a"))
        XCTAssertNotNil(here)
    }

    func testASyncAskedForBeforeAnyStartOrAfterOneThatFailedSaysSo() async throws {
        let phone = Phone()
        do {
            try await phone.core.syncNow()
            XCTFail("no start")
        } catch { XCTAssertEqual(error as? SyncCoreError, .notStarted) }
        let ledger = SlowLedger()
        await ledger.fail()
        let core = SyncCore(store: MemoryLocalStore(), ledger: ledger, transport: phone.patient, host: nil)
        await core.start()
        do {
            try await core.syncNow()
            XCTFail("the ledger could not be read")
        } catch { XCTAssertEqual(error as? SyncCoreError, .held(.failed(SyncFailureWords.recordsNotRead))) }
    }
}

// MARK: - Helpers

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isSet: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}

/// A brain that takes its time over the first records it gets.
actor SlowBrain: SyncTransportDelegate {
    private(set) var events: [String] = []
    private(set) var isAtWork = false
    private var over: CheckedContinuation<Void, Never>?
    private let isQuick: Bool
    init(isQuick: Bool = false) { self.isQuick = isQuick }

    func handle(_ event: TransportEvent) async {
        switch event {
        case .fetched where !isQuick:
            isAtWork = true
            await withCheckedContinuation { over = $0 }
            isAtWork = false
            events.append("fetched")
        case .didFetch(nil): events.append("didFetch")
        default: break
        }
    }
    func recordToSend(_ key: SyncKey) async -> OutgoingRecord? { nil }
    func finish() { over?.resume(); over = nil }
}

/// A road that begins a fetch, brings something and returns without having told an end.
actor EndlessRoad: SyncTransport {
    private var delegate: (any SyncTransportDelegate)?
    func start(delegate: any SyncTransportDelegate) async { self.delegate = delegate }
    func stop() async {}
    func pending() async -> [PendingChange] { [] }
    func add(_ changes: [PendingChange]) async {}
    func remove(_ changes: [PendingChange]) async {}
    func fetch() async throws { await delegate?.handle(.willFetch) }
    func send() async throws {}
    func reset() async {}
}

/// A zone of several pages, each long on its way. As `CloudKitTransport`: that the zone changed is iCloud's first answer, and it is
/// not given again to a fetch that goes on where another was cut off.
actor PagedRoad: SyncTransport {
    private let pages: Int
    private let each: TimeInterval
    private let clock: ManualSyncClock
    private var delegate: (any SyncTransportDelegate)?
    private var isOwed = false
    private var arrival: Task<Bool, Never>?
    private(set) var arrived = 0
    var isDone: Bool { arrived == pages && !isOwed }

    init(pages: Int, each: TimeInterval, clock: ManualSyncClock) {
        self.pages = pages
        self.each = each
        self.clock = clock
    }

    func start(delegate: any SyncTransportDelegate) async { self.delegate = delegate }
    func stop() async {}
    func pending() async -> [PendingChange] { [] }
    func add(_ changes: [PendingChange]) async {}
    func remove(_ changes: [PendingChange]) async {}
    func send() async throws {}
    func reset() async {}
    private var isFetching = false
    private var isCutOff = false
    func cutOff() {
        isCutOff = true
        arrival?.cancel()
    }
    /// The call has returned when this does (T15).
    func giveUp(_ work: SyncWork) async {
        guard isFetching else { return }
        cutOff()
        while isFetching { await Task.yield() }
    }

    func fetch() async throws {
        isFetching = true
        isCutOff = false
        defer { isFetching = false }
        await delegate?.handle(.willFetch)
        if !isOwed { await delegate?.heardFromICloud(.fetch) }
        isOwed = true
        while arrived < pages {
            let clock = self.clock, each = self.each
            let page = Task { (try? await clock.sleep(for: each)) != nil }
            arrival = page
            if isCutOff { page.cancel() }
            guard await page.value else { throw SyncTrouble(.ended, "Sync stopped early") }
            arrived += 1
            await delegate?.handle(.fetched(changed: [], removed: []))
        }
        isOwed = false
        await delegate?.handle(.didFetch(error: nil))
    }
}

/// A send that takes as long as the test wants, with fetches beside it.
actor ParallelRoad: SyncTransport {
    private var over: CheckedContinuation<Void, Never>?
    private var delegate: (any SyncTransportDelegate)?
    var isSending: Bool { over != nil }
    func start(delegate: any SyncTransportDelegate) async { self.delegate = delegate }
    func stop() async {}
    func pending() async -> [PendingChange] { [] }
    func add(_ changes: [PendingChange]) async {}
    func remove(_ changes: [PendingChange]) async {}
    func fetch() async throws { await delegate?.handle(.willFetch); await delegate?.handle(.didFetch(error: nil)) }
    func send() async throws { await withCheckedContinuation { over = $0 } }
    func finishSending() { over?.resume(); over = nil }
    func reset() async {}
}

/// A ledger whose first read waits for the test, or fails.
actor SlowLedger: SyncLedger {
    nonisolated let memory = MemoryLedger()
    private var isOpen = false
    private var fails = false
    private var waiting: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiting != nil }
    struct Unreadable: Error {}

    func open() { isOpen = true; waiting?.resume(); waiting = nil }
    func fail() { fails = true; isOpen = true }
    func entries() async throws -> [LedgerEntry] {
        if !isOpen { await withCheckedContinuation { waiting = $0 } }
        if fails { throw Unreadable() }
        return try await memory.entries()
    }
    func deferred() async throws -> [CloudRecord] { try await memory.deferred() }
    func fact(_ name: String) async throws -> Data? { try await memory.fact(name) }
    func facts(prefix: String) async throws -> [String: Data] { try await memory.facts(prefix: prefix) }
    func loadTransportState() async -> Data? { await memory.loadTransportState() }
    func saveTransportState(_ state: Data?) async { await memory.saveTransportState(state) }
    func write(_ write: LedgerWrite) async throws { try await memory.write(write) }
    func reset() async throws { try await memory.reset() }
}
