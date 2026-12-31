import XCTest
@testable import HITListCore

#if DEBUG
/// Section 8: **a deletion that arrives never takes with it an item made or changed after it**, whichever of the two reaches
/// iCloud first (round 45, found by the review of brief 247). The phone, away, deletes a task; the Mac then changes one of its
/// sub-tasks. When the Mac's change was in iCloud before the phone was back, the usual order, the sub-task was deleted
/// everywhere: it was "unchanged since its base" by then, and went with the task above it.
final class SyncCoreLaterThanTheDeletionTests: XCTestCase {
    private typealias Rig = SyncCoreSimulationTests
    private func key(_ name: String) -> SyncKey { SyncKey(type: "TaskItem", name: name) }

    /// These devices, agreeing on `records`. One record a page when `pageSize` is 1, in the order iCloud keeps them.
    private func devices(_ records: [SyncRecord], on names: [String] = ["Phone", "Mac"], pageSize: Int = 4) async -> SyncSimulation {
        var config = SimConfig()
        config.fetchPageSize = pageSize
        config.shuffleFetches = false
        let sim = SyncSimulation(seed: 1, config: config, brain: SyncCoreSimBrain.make)
        for name in names { await sim.addDevice(name) }
        await sim.play(records.map { .act(names[0], .put($0)) } + names.map { .sync($0) } + [.sync(names[0])])
        return sim
    }

    private let family = [SyncCoreSimulationTests.task("P", "The task"),
                          SyncCoreSimulationTests.task("C", "A line", ["parent": .reference("P")]),
                          SyncCoreSimulationTests.task("U", "A line nobody touched", ["parent": .reference("P")]),
                          SyncCoreSimulationTests.task("T", "A task of its own")]

    /// Both away: the phone deletes the task, a second passes, the Mac does `later`. Then one is back before the other, and
    /// everybody syncs.
    private func apart(_ sim: SyncSimulation, macIsBackFirst: Bool, _ later: [SimAction]) async {
        await sim.play([.fault("Phone", .network(up: false)), .fault("Mac", .network(up: false)),
                        .advance(milliseconds: 1000), .act("Phone", .delete(key("P"))), .advance(milliseconds: 1000)]
                       + later.map { .act("Mac", $0) })
        let order = macIsBackFirst ? ["Mac", "Phone"] : ["Phone", "Mac"]
        for name in order { await sim.play([.fault(name, .network(up: true)), .sync(name)]) }
        await sim.play([.sync("Phone"), .sync("Mac"), .sync("Phone"), .sync("Mac")])
    }

    private func held(_ sim: SyncSimulation, _ device: String, _ name: String) async -> SyncRecord? {
        await sim.device(device)?.store.record(key(name))
    }

    private func isGone(_ sim: SyncSimulation, _ name: String, file: StaticString = #filePath, line: UInt = #line, _ what: String = "") async {
        for device in await sim.deviceNames {
            let record = await held(sim, device, name)
            XCTAssertNil(record, "\(name) on \(device) \(what)", file: file, line: line)
        }
        let there = await sim.cloud.record(key(name))
        XCTAssertNotEqual(there?.record.isDeleted, false, "\(name) in iCloud \(what)", file: file, line: line)
    }

    private func stays(_ sim: SyncSimulation, _ name: String, titled title: String, _ what: String = "", file: StaticString = #filePath,
                       line: UInt = #line) async {
        for device in await sim.deviceNames {
            let record = await held(sim, device, name)
            XCTAssertEqual(record?["title"], .string(title), "\(name) on \(device) \(what)", file: file, line: line)
            XCTAssertNil(record?["parent"], "a task of its own on \(device) \(what)", file: file, line: line)
        }
        let there = await sim.cloud.record(key(name))
        XCTAssertEqual(there?.record.isDeleted, false, "\(name) in iCloud \(what)", file: file, line: line)
    }

    private func everythingHolds(_ sim: SyncSimulation, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) async {
        let findings = await sim.check()
        XCTAssertEqual(findings, [], what, file: file, line: line)
    }

    // MARK: - Changed, made or moved there after the deletion

    func testALineChangedAfterItsTaskWasDeletedStaysWhicheverIsInICloudFirst() async {
        for macIsBackFirst in [false, true] {
            let what = macIsBackFirst ? "(the change first)" : "(the deletion first)"
            let sim = await devices(family)
            await apart(sim, macIsBackFirst: macIsBackFirst, [.edit(key("C"), ["title": .string("Changed after")])])
            await stays(sim, "C", titled: "Changed after", what)
            await isGone(sim, "P", what)
            await isGone(sim, "U", what)
            let there = await sim.cloud.record(key("C"))
            XCTAssertEqual(there?.record["parent"], .reference("P"), "iCloud keeps the reference (section 8) \(what)")
            await everythingHolds(sim, what)
        }
    }

    func testALineMadeAfterItsTaskWasDeletedStaysWhicheverIsInICloudFirst() async {
        for macIsBackFirst in [false, true] {
            let what = macIsBackFirst ? "(the line first)" : "(the deletion first)"
            let sim = await devices(family)
            await apart(sim, macIsBackFirst: macIsBackFirst, [.put(Rig.task("N", "Made after", ["parent": .reference("P")]))])
            await stays(sim, "N", titled: "Made after", what)
            await isGone(sim, "P", what)
            await isGone(sim, "C", what)
            await everythingHolds(sim, what)
        }
    }

    /// The worst of it: a whole task of its own, moved under the other after that was deleted elsewhere. Nobody deleted it.
    func testATaskMovedUnderADeletedOneStaysWhicheverIsInICloudFirst() async {
        for macIsBackFirst in [false, true] {
            let what = macIsBackFirst ? "(the move first)" : "(the deletion first)"
            let sim = await devices(family)
            await apart(sim, macIsBackFirst: macIsBackFirst, [.edit(key("T"), ["parent": .reference("P")])])
            await stays(sim, "T", titled: "A task of its own", what)
            await isGone(sim, "P", what)
            await everythingHolds(sim, what)
        }
    }

    /// A device that did neither, and only heard of the change, decides the same: it depends on the two times and on nothing
    /// a device happens to know.
    func testADeviceThatOnlyHeardOfTheChangeKeepsItToo() async {
        for order in [["Mac", "Pad", "Phone", "Pad", "Mac"], ["Phone", "Pad", "Mac", "Pad"], ["Mac", "Phone", "Pad", "Mac"]] {
            let sim = await devices(family, on: ["Phone", "Mac", "Pad"])
            await sim.play([.fault("Phone", .network(up: false)), .advance(milliseconds: 1000), .act("Phone", .delete(key("P"))),
                            .advance(milliseconds: 1000), .act("Mac", .edit(key("C"), ["title": .string("Changed after")])),
                            .fault("Phone", .network(up: true))] + order.map { .sync($0) })
            await everythingHolds(sim, "\(order)")
            await stays(sim, "C", titled: "Changed after", "\(order)")
            await isGone(sim, "U", "\(order)")
        }
    }

    /// Both online and at it at once: the two saves of the line meet in iCloud, whichever is there first (T6).
    func testADeletionAndALaterChangeThatMeetInICloud() async {
        for macIsFirst in [false, true] {
            let sim = await devices(family)
            await sim.play([.advance(milliseconds: 1000), .act("Phone", .delete(key("P"))), .advance(milliseconds: 5),
                            .act("Mac", .edit(key("C"), ["title": .string("Changed after")]))])
            await sim.play(macIsFirst ? [.sendByItself("Mac"), .sendByItself("Phone")] : [.sendByItself("Phone"), .sendByItself("Mac")])
            await sim.play([.sync("Phone"), .sync("Mac"), .sync("Phone"), .sync("Mac")])
            await stays(sim, "C", titled: "Changed after", "Mac first: \(macIsFirst)")
            await isGone(sim, "P", "Mac first: \(macIsFirst)")
            await everythingHolds(sim, "Mac first: \(macIsFirst)")
        }
    }

    /// Two levels (two devices can make them, until the app's nightly tidying): what is under a line that goes is looked at by
    /// itself.
    func testALineOfALineIsLookedAtByItself() async {
        for macIsBackFirst in [false, true] {
            let sim = await devices(family + [Rig.task("G", "A line of the line", ["parent": .reference("C")])])
            await apart(sim, macIsBackFirst: macIsBackFirst, [.edit(key("G"), ["title": .string("Changed after")])])
            await stays(sim, "G", titled: "Changed after", "Mac first: \(macIsBackFirst)")
            await isGone(sim, "C", "Mac first: \(macIsBackFirst)")
            await everythingHolds(sim, "Mac first: \(macIsBackFirst)")
        }
    }

    // MARK: - What must still go

    /// Changed before the deletion, by a device the deleting one had not heard from: the task went with all that was in it.
    func testALineChangedBeforeItsTaskWasDeletedGoesWhicheverIsInICloudFirst() async {
        for macIsBackFirst in [false, true] {
            let sim = await devices(family)
            await sim.play([.fault("Phone", .network(up: false)), .fault("Mac", .network(up: false)), .advance(milliseconds: 1000),
                            .act("Mac", .edit(key("C"), ["title": .string("Changed before")])), .advance(milliseconds: 1000),
                            .act("Phone", .delete(key("P")))])
            for name in macIsBackFirst ? ["Mac", "Phone"] : ["Phone", "Mac"] {
                await sim.play([.fault(name, .network(up: true)), .sync(name)])
            }
            await sim.play([.sync("Phone"), .sync("Mac"), .sync("Phone"), .sync("Mac")])
            for name in ["P", "C", "U"] { await isGone(sim, name, "Mac first: \(macIsBackFirst)") }
            await everythingHolds(sim, "Mac first: \(macIsBackFirst)")
        }
    }

    /// A contest at the same millisecond goes to the deletion (section 5).
    func testALineChangedInTheSameMillisecondGoes() async {
        for macIsBackFirst in [false, true] {
            let sim = await devices(family)
            await sim.play([.fault("Phone", .network(up: false)), .fault("Mac", .network(up: false)), .advance(milliseconds: 1000),
                            .act("Phone", .delete(key("P"))), .act("Mac", .edit(key("C"), ["title": .string("At once")]))])
            for name in macIsBackFirst ? ["Mac", "Phone"] : ["Phone", "Mac"] {
                await sim.play([.fault(name, .network(up: true)), .sync(name)])
            }
            await sim.play([.sync("Phone"), .sync("Mac"), .sync("Phone"), .sync("Mac")])
            await isGone(sim, "C", "Mac first: \(macIsBackFirst)")
            await everythingHolds(sim, "Mac first: \(macIsBackFirst)")
        }
    }

    /// The deleting device's clock runs a minute behind, and it had seen the line: by the clocks the line was changed after the
    /// deletion, and yet the person deleted it with the task. Its own marker says so (it is never earlier than the version it
    /// deletes), and it comes in the same send, in a page of its own at the worst.
    func testALineTheDeletingDeviceHadSeenGoesThoughItsClockRunsBehind() async {
        for pageSize in [1, 4] {
            let sim = await devices(family, on: ["Phone", "Mac", "Pad"], pageSize: pageSize)
            let ahead = SyncValue.millis(await sim.clock.millis + 60_000)
            await sim.play([.advance(milliseconds: 1000),
                            .act("Mac", .edit(key("C"), ["title": .string("Changed by a clock ahead"), "updatedAt": ahead])),
                            .sync("Mac"), .sync("Phone"), .sync("Pad"), .advance(milliseconds: 1000), .act("Phone", .delete(key("P"))),
                            .sync("Phone"), .sync("Mac"), .sync("Pad")])
            for name in ["P", "C", "U"] { await isGone(sim, name, "pages of \(pageSize)") }
            let marker = await sim.cloud.record(key("C"))?.record.deletedAt
            XCTAssertEqual(marker.map { SyncValue.date($0) }, ahead, "never earlier than the version it deletes")
            await sim.play([.sync("Phone"), .sync("Mac"), .sync("Pad")])
            for name in ["P", "C", "U"] { await isGone(sim, name, "and it stays gone, pages of \(pageSize)") }
        }
    }

    // MARK: - The task comes back

    /// The phone's person puts the task back (a restore: the same key again): the line that stayed goes back under it everywhere.
    func testATaskPutBackTakesItsLineInAgain() async {
        for macIsBackFirst in [false, true] {
            let sim = await devices(family)
            await apart(sim, macIsBackFirst: macIsBackFirst, [.edit(key("C"), ["title": .string("Changed after")])])
            await sim.play([.advance(milliseconds: 1000), .act("Phone", .put(family[0])), .sync("Phone"), .sync("Mac"), .sync("Phone")])
            for device in ["Phone", "Mac"] {
                let line = await held(sim, device, "C")
                XCTAssertEqual(line?["title"], .string("Changed after"), "\(device), Mac first: \(macIsBackFirst)")
                XCTAssertEqual(line?["parent"], .reference("P"), "under its task again on \(device), Mac first: \(macIsBackFirst)")
            }
            await everythingHolds(sim, "Mac first: \(macIsBackFirst)")
        }
    }

    /// A device whose memory is lost later merges with the markers alone (M6): none is earlier than what it deleted, so nothing
    /// comes back through one, and nothing that stayed goes.
    func testAMergeWithoutAMemoryAfterwardsChangesNothing() async {
        for macIsBackFirst in [false, true] {
            let sim = await devices(family, on: ["Phone", "Mac", "Pad"])
            await sim.play([.fault("Pad", .network(up: false))])
            await apart(sim, macIsBackFirst: macIsBackFirst, [.edit(key("C"), ["title": .string("Changed after")])])
            await sim.play([.fault("Pad", .network(up: true)), .relaunch("Pad", keepLedger: false), .sync("Pad"), .sync("Mac"), .sync("Phone")])
            await stays(sim, "C", titled: "Changed after", "Mac first: \(macIsBackFirst)")
            await isGone(sim, "U", "Mac first: \(macIsBackFirst)")
            await everythingHolds(sim, "Mac first: \(macIsBackFirst)")
        }
    }
}
#endif
