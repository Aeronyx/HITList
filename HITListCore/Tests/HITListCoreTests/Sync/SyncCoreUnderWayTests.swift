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
}
#endif
