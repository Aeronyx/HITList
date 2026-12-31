import XCTest
@testable import HITListCore

#if DEBUG
/// What a person does to an item **while its save is on its way**, or while nobody knows whether it arrived (the review of brief
/// 240; the simulation can't see it: its people never act in the middle of a sync).
final class SyncCoreUnderWayTests: XCTestCase {
    private typealias Phone = PatientTransportTests.Phone

    private func later(_ title: String, by seconds: TimeInterval) -> [String: SyncValue?] {
        ["title": .string(title), "updatedAt": at(seconds)]
    }

    /// The person changes a task they have just made, over a line that swallows iCloud's answers. The first save had arrived; the
    /// second try, with the change in it, did not. iCloud then sends back the first: the change is the person's later one.
    func testAChangeMadeWhileANewTasksFirstSaveHadNoAnswerIsKept() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(task("a", "Call the plumber", updated: 1))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang(after: 1, onceTaken: true) // the fetch goes through, and iCloud takes the save
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.road.isHanging && phone.clock.asleep > 0 }
        let arrived = await phone.cloud.record(taskKey("a"))
        XCTAssertEqual(arrived?.record["title"], .string("Call the plumber"), "setup: it is in iCloud, and nobody heard")

        await phone.store.edit(taskKey("a"), later("Call the plumber about the tap", by: 5))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang() // the second try carries the change, and hangs before iCloud has it
        phone.clock.advance(by: 16)
        await until { phone.around.tries.count == 1 }
        await until { await phone.road.isHanging && phone.clock.asleep > 0 }
        phone.clock.advance(by: 16)
        _ = await sync.result

        // The line lives again.
        for _ in 0..<2 { try await phone.core.syncNow() }
        let here = await phone.store.record(taskKey("a"))
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertEqual(here?["title"], .string("Call the plumber about the tap"))
        XCTAssertEqual(there?.record["title"], .string("Call the plumber about the tap"))
    }

    /// The same, and iOS ends the app before the line lives again.
    func testTheSameWhenTheAppWasEndedMeanwhile() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(task("a", "Call the plumber", updated: 1))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang(after: 1, onceTaken: true)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.road.isHanging && phone.clock.asleep > 0 }
        await phone.store.edit(taskKey("a"), later("Call the plumber about the tap", by: 5))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang()
        phone.clock.advance(by: 16)
        await until { phone.around.tries.count == 1 }
        await until { await phone.road.isHanging && phone.clock.asleep > 0 }
        await phone.core.stop()
        _ = await sync.result

        let again = Phone(cloud: phone.cloud, store: phone.store, ledger: phone.ledger)
        await again.core.start()
        for _ in 0..<2 { try await again.core.syncNow() }
        let here = await again.store.record(taskKey("a"))
        let there = await again.cloud.record(taskKey("a"))
        XCTAssertEqual(here?["title"], .string("Call the plumber about the tap"))
        XCTAssertEqual(there?.record["title"], .string("Call the plumber about the tap"))
    }

    /// The first save arrived and its answer did not; the Mac then gave the task a note. The phone's next sync can fetch nothing and
    /// sends all the same (section 6a), so the two meet as a conflict (T6): what each of them changed stays, as when a fetch comes first.
    func testAChangeHereAndOneElsewhereBothStayWhenTheSendGoesWithoutAFetch() async throws {
        let phone = try await Phone(patience: .once).ready()
        await phone.store.put(task("a", "Call the plumber", updated: 1))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.loseNextResponse()
        _ = await Task { try await phone.core.syncNow() }.result
        let arrived = await phone.cloud.record(taskKey("a"))
        XCTAssertEqual(arrived?.record["title"], .string("Call the plumber"), "setup: it is in iCloud, and nobody heard")

        await phone.cloud.poke(taskKey("a"), ["notes": .string("Ring twice"), "updatedAt": at(5)])
        await phone.store.edit(taskKey("a"), later("Call the plumber about the tap", by: 9))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.trouble(SyncTrouble(.network, "x")) // nothing can be fetched
        _ = await Task { try await phone.core.syncNow() }.result
        for _ in 0..<2 { try await phone.core.syncNow() }
        for record in [await phone.store.record(taskKey("a")), await phone.cloud.record(taskKey("a"))?.record] {
            XCTAssertEqual(record?["title"], .string("Call the plumber about the tap"))
            XCTAssertEqual(record?["notes"], .string("Ring twice"))
        }
    }

    /// The same with a task iCloud has long held, and iOS ends the app between the two sends: the first change arrived and nobody
    /// heard, the second is sent by the next launch, which can fetch nothing. The Mac's later note is no reason to take the first back.
    func testTheSameWithATaskICloudHasLongHeldWhenTheAppWasEndedMeanwhile() async throws {
        let first = try await Phone([task("a", "Call the plumber")], patience: .once).ready()
        await first.store.edit(taskKey("a"), later("Call the plumber today", by: 1))
        await first.core.localChanged([taskKey("a")])
        await first.road.loseNextResponse()
        _ = await Task { try await first.core.syncNow() }.result
        await first.core.stop()

        let phone = Phone(cloud: first.cloud, store: first.store, ledger: first.ledger, patience: .once)
        await phone.store.edit(taskKey("a"), later("Call the plumber tomorrow", by: 5))
        await phone.cloud.poke(taskKey("a"), ["notes": .string("Ring twice"), "updatedAt": at(9)])
        await phone.core.start()
        await phone.road.trouble(SyncTrouble(.network, "x")) // nothing can be fetched
        _ = await Task { try await phone.core.syncNow() }.result
        for _ in 0..<2 { try await phone.core.syncNow() }
        for record in [await phone.store.record(taskKey("a")), await phone.cloud.record(taskKey("a"))?.record] {
            XCTAssertEqual(record?["title"], .string("Call the plumber tomorrow"))
            XCTAssertEqual(record?["notes"], .string("Ring twice"))
        }
    }

    /// Made, and deleted in the second its save is on its way: iCloud's "saved" comes after the deletion was taken down.
    func testATaskDeletedWhileItsFirstSaveIsOnItsWayStaysDeleted() async throws {
        let phone = try await Phone().ready()
        await phone.store.put(task("a", "By mistake", updated: 1))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang(after: 1, onceTaken: true)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.road.isHanging }
        await phone.store.delete(taskKey("a"))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.letGo() // iCloud's answer, a moment later
        try await sync.value
        for _ in 0..<2 { try await phone.core.syncNow() }
        let here = await phone.store.record(taskKey("a"))
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertNil(here, "it came back")
        XCTAssertEqual(there?.record.isDeleted, true)
    }

    /// The same with a task iCloud has long held, changed and then deleted.
    func testATaskDeletedWhileAChangeToItIsOnItsWayStaysDeleted() async throws {
        let phone = try await Phone([task("a", "Water the plants")]).ready()
        await phone.store.edit(taskKey("a"), later("Water the ferns", by: 5))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.hang(after: 1, onceTaken: true)
        let sync = Task { try await phone.core.syncNow() }
        await until { await phone.road.isHanging }
        await phone.store.delete(taskKey("a"))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.letGo()
        try await sync.value
        for _ in 0..<2 { try await phone.core.syncNow() }
        let here = await phone.store.record(taskKey("a"))
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertNil(here, "it came back")
        XCTAssertEqual(there?.record.isDeleted, true)
    }

    /// The first device of an account sends the zone's own record; it arrives, and the answer is lost. The next fetch brings it, and
    /// nothing waits any more: not "1 change waiting" for good, with a sync every ten minutes for a change there is not.
    func testTheZonesOwnRecordThatArrivedUnheardIsWaitedForNoLonger() async throws {
        let phone = Phone([task("a", "Call the plumber")], patience: .once)
        await phone.core.start()
        await phone.road.loseNextResponse()
        _ = await Task { try await phone.core.syncNow() }.result
        let arrived = await phone.cloud.record(SyncCore.metaKey)
        XCTAssertNotNil(arrived, "setup: it is in iCloud, and nobody heard")
        try await phone.core.syncNow()
        let status = await phone.core.status
        XCTAssertEqual(status.waiting, 0)
        XCTAssertTrue(status.isSynced, "\(status)")
    }

    // MARK: The update from 1.0.3

    /// What 1.0.3 writes down of a send without an answer (its own shape, copied from its source): the last one, and no `earlier`.
    private struct SendAs103WroteIt: Codable {
        var epoch: Int
        var record: SyncRecord
    }

    /// The update comes between a save whose answer was lost and the next sync. What 1.0.3 wrote down of it still counts: a change
    /// here after it and one on the Mac both stay.
    func testASend103RememberedStillCountsAfterTheUpdate() async throws {
        let old = try await Phone(patience: .once).ready()
        await old.store.put(task("a", "Call the plumber", updated: 1))
        await old.core.localChanged([taskKey("a")])
        await old.road.loseNextResponse()
        _ = await Task { try await old.core.syncNow() }.result
        await old.core.stop()
        let name = SyncCore.sentFact(taskKey("a"))
        let written = try await old.ledger.facts(prefix: name)[name]
        var write = LedgerWrite()
        let as103 = try JSONEncoder().encode(try JSONDecoder().decode(SendAs103WroteIt.self, from: XCTUnwrap(written, "setup: it was written down")))
        XCTAssertFalse(String(decoding: as103, as: UTF8.self).contains("earlier"))
        write.facts[name] = as103
        try await old.ledger.write(write)
        await old.cloud.poke(taskKey("a"), ["notes": .string("Ring twice"), "updatedAt": at(3)])
        await old.store.edit(taskKey("a"), later("Call the plumber about the tap", by: 5))

        let phone = Phone(cloud: old.cloud, store: old.store, ledger: old.ledger, patience: .once)
        await phone.core.start()
        for _ in 0..<2 { try await phone.core.syncNow() }
        for record in [await phone.store.record(taskKey("a")), await phone.cloud.record(taskKey("a"))?.record] {
            XCTAssertEqual(record?["title"], .string("Call the plumber about the tap"))
            XCTAssertEqual(record?["notes"], .string("Ring twice"))
        }
    }

    /// And back: 1.0.3, put on again over this build, finds the last send where it looks for it, as it always did.
    func test103ReadsTheLastSendOfSeveralThisBuildRemembered() async throws {
        let phone = Phone()
        let first = task("a", "Call the plumber", updated: 1), last = task("a", "Call the plumber today", updated: 5)
        let fact = await phone.core.rememberedFact([first, last])
        XCTAssertEqual(try JSONDecoder().decode(SendAs103WroteIt.self, from: XCTUnwrap(fact)).record, last)
    }

    // MARK: While what iCloud holds is being settled

    /// A device whose person does something at one moment of the engine's reading, with a pretend iCloud that has taken `records`
    /// from it and whose answer was lost.
    private func busy(_ records: [SyncRecord], pageSize: Int = 200) async throws -> (core: SyncCore, store: BusyStore, cloud: FakeCloud) {
        let store = BusyStore(), cloud = FakeCloud(), ledger = MemoryLedger()
        let road = FakeTransport(cloud: cloud, device: "Phone", state: ledger, options: .init(fetchPageSize: pageSize))
        let core = SyncCore(store: store, ledger: ledger, transport: PatientTransport(road: road, patience: .once), host: nil,
                            clock: { epoch.addingTimeInterval(100) })
        await core.start()
        try await core.syncNow()
        for record in records { await store.memory.put(record) }
        await core.localChanged(Set(records.map(\.key)))
        await road.loseNextResponse()
        _ = await Task { try await core.syncNow() }.result
        let there = await cloud.records().map(\.key)
        for record in records { XCTAssertTrue(there.contains(record.key), "setup: it is in iCloud, and nobody heard") }
        return (core, store, cloud)
    }

    /// The deletion falls between the engine's two questions, what was deleted and what is here.
    func testATaskDeletedInTheMomentICloudsCopyIsSettledStaysDeleted() async throws {
        let phone = try await busy([task("a", "By mistake", updated: 1)])
        await phone.store.once(.deletionsRead) { await $0.delete(taskKey("a")) }
        for _ in 0..<3 {
            try await phone.core.syncNow()
            await phone.core.localChanged([taskKey("a")])
        }
        let here = await phone.store.memory.record(taskKey("a"))
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertNil(here, "it came back")
        XCTAssertEqual(there?.record.isDeleted, true)
    }

    /// Two tasks arrive together. The person changes the one and deletes the other while they are being settled: the one is
    /// decided again, and the deletion noted with it.
    func testATaskDeletedWhileAnotherIsSettledAgainStaysDeleted() async throws {
        let phone = try await busy([task("a", "By mistake", updated: 1), task("b", "Buy milk", updated: 1)])
        await phone.cloud.poke(taskKey("b"), ["notes": .string("Two bottles"), "updatedAt": at(5)])
        await phone.store.once(.itemsRead) {
            await $0.edit(taskKey("b"), ["title": .string("Buy oat milk"), "updatedAt": at(9)])
            await $0.delete(taskKey("a"))
        }
        for _ in 0..<3 {
            try await phone.core.syncNow()
            await phone.core.localChanged([taskKey("a"), taskKey("b")])
        }
        let here = await phone.store.memory.record(taskKey("a"))
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertNil(here, "it came back")
        XCTAssertEqual(there?.record.isDeleted, true)
        let other = await phone.cloud.record(taskKey("b"))?.record
        XCTAssertEqual(other?["title"], .string("Buy oat milk"))
        XCTAssertEqual(other?["notes"], .string("Two bottles"))
    }

    /// The same between a compare's two questions. The item is not missing, and nothing is fetched again for it.
    func testATaskDeletedInTheMomentOfACompareIsNotTakenForMissing() async throws {
        let phone = try await busy([task("a", "By mistake", updated: 1)])
        try await phone.core.syncNow()
        await phone.store.once(.deletionsRead) { await $0.delete(taskKey("a")) }
        await phone.core.localChanged(nil)
        let waiting = await phone.core.status.waiting
        XCTAssertEqual(waiting, 1, "its marker")
        try await phone.core.syncNow()
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertEqual(there?.record.isDeleted, true)
    }

    /// Two changes arrive, a page each, and the person deletes the first task as the first page is compared.
    func testATaskDeletedWhileItsPageIsComparedStaysDeleted() async throws {
        let phone = try await busy([task("a", "By mistake", updated: 1), task("b", "Buy milk", updated: 1)], pageSize: 1)
        try await phone.core.syncNow()
        for name in ["a", "b"] { await phone.cloud.poke(taskKey(name), ["notes": .string("From the Mac"), "updatedAt": at(5)]) }
        // Asked as the page is settled, and again as it is compared.
        await phone.store.once(.deletionsRead, after: 1) { await $0.delete(taskKey("a")) }
        for _ in 0..<3 {
            try await phone.core.syncNow()
            await phone.core.localChanged([taskKey("a")])
        }
        let here = await phone.store.memory.record(taskKey("a"))
        let there = await phone.cloud.record(taskKey("a"))
        XCTAssertNil(here, "it came back")
        XCTAssertEqual(there?.record.isDeleted, true)
    }
}

/// A store whose person acts at one moment of the engine's reading.
actor BusyStore: SyncLocalStore {
    enum Moment { case deletionsRead, itemsRead }
    nonisolated let memory = MemoryLocalStore()
    private var act: (moment: Moment, after: Int, what: @Sendable (MemoryLocalStore) async -> Void)?

    /// `after`: how many of these moments pass first.
    func once(_ moment: Moment, after: Int = 0, _ what: @escaping @Sendable (MemoryLocalStore) async -> Void) { act = (moment, after, what) }

    private func reached(_ moment: Moment) async {
        guard let act, act.moment == moment else { return }
        guard act.after == 0 else { return self.act = (act.moment, act.after - 1, act.what) }
        self.act = nil
        await act.what(memory)
    }

    func deletions() async throws -> Set<SyncKey> {
        let told = try await memory.deletions()
        await reached(.deletionsRead)
        return told
    }

    func records(_ keys: Set<SyncKey>) async throws -> [SyncRecord] {
        let here = try await memory.records(keys)
        await reached(.itemsRead)
        return here
    }

    func records() async throws -> [SyncRecord] { try await memory.records() }
    func apply(_ writes: [LocalWrite]) async throws -> Set<SyncKey> { try await memory.apply(writes) }
    func forget(deletions: Set<SyncKey>) async throws { try await memory.forget(deletions: deletions) }
}
#endif
