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

        await phone.cloud.poke(taskKey("a"), ["notes": .string("He is called Sam"), "updatedAt": at(5)])
        await phone.store.edit(taskKey("a"), later("Call the plumber about the tap", by: 9))
        await phone.core.localChanged([taskKey("a")])
        await phone.road.trouble(SyncTrouble(.network, "x")) // nothing can be fetched
        _ = await Task { try await phone.core.syncNow() }.result
        for _ in 0..<2 { try await phone.core.syncNow() }
        for record in [await phone.store.record(taskKey("a")), await phone.cloud.record(taskKey("a"))?.record] {
            XCTAssertEqual(record?["title"], .string("Call the plumber about the tap"))
            XCTAssertEqual(record?["notes"], .string("He is called Sam"))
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
}
#endif
