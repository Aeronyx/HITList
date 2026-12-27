import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review 218: Undo last import on the Mac while the phone holds something the Mac has not fetched yet. Each device is the
/// app's own engine on one pretend iCloud (brief 143's rig). **All three failed on 1eac9a27.** What the phone has not sent yet
/// survives (in the Inbox); what it has sent and the Mac had not fetched did not: Undo fetches it first now.
@MainActor
final class Review218SyncTests: XCTestCase {
    private typealias Device = SyncEngineTwoDeviceTests.Device
    private typealias Road = TodoistLastImportTests.Road
    private var devices: [Device] = []
    private var folder: URL!
    private let now = Date()

    override func setUp() async throws {
        StubTodoist.reset()
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-r218-sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
        StubTodoist.reset()
        try? FileManager.default.removeItem(at: folder)
    }

    /// The first import made on the Mac, and on the phone by sync.
    private func pair() async throws -> (mac: Device, phone: Device, road: Road, onPhone: Road, later: MadeUpTodoist) {
        let cloud = FakeCloud(), day0 = now.addingTimeInterval(-24 * 86_400)
        let mac = Device("Mac", cloud: cloud), phone = Device("Phone", cloud: cloud)
        devices += [mac, phone]
        for device in devices { device.engine.echo = nil; await device.start() }
        let road = Road("mac", folder: folder, now: now, container: mac.container), onPhone = Road("phone", folder: folder, now: now, container: phone.container)
        // The app's own call (`TodoistImportModel.hearing`): what the phone has sent is fetched before Undo.
        road.hearFirst = { await mac.engine.hearsWithin(.seconds(15), reason: "Undo last import") }
        try await road.firstImport(MadeUpTodoist.dayZero(now: now, day0: day0), on: day0)
        try await mac.sync()
        try await phone.sync()
        XCTAssertEqual(try onPhone.open(), try road.open(), "setup")
        return (mac, phone, road, onPhone, MadeUpTodoist.later(now: now, day0: day0))
    }

    private func settle(_ mac: Device, _ phone: Device) async throws {
        for _ in 0..<3 { try await mac.sync(); try await phone.sync() }
    }

    /// He adds a checklist line on the phone; it is in iCloud, and the Mac has not fetched it when he presses Undo there.
    /// "A task holding a checklist line you added stays": the Mac does not know of the line and removes the task; the phone
    /// takes the task's deletion for the line's too (it was sent and is unchanged), and its marker takes the line from the
    /// Mac. It is on no device, and not in the backup the Mac saved first.
    func testALineAddedOnThePhoneIsNotLostToUndoOnTheMac() async throws {
        let (mac, phone, road, onPhone, later) = try await pair()
        try TaskActions.addSubtask("Mine: find the screws", to: try onPhone.task("Build the desk"), in: phone.context)
        try await phone.sync()
        var backup: Snapshot?
        road.model = road.makeModel(backup: { backup = try SnapshotBuilder.build(from: $0) })
        try await Task.sleep(for: .milliseconds(20))
        try await road.undo()
        try await road.connectAndImport(later)
        try await settle(mac, phone)
        func here(_ road: Road) throws -> Bool { try road.fetch(TaskItem.self).contains { $0.title == "Mine: find the screws" } }
        XCTAssertTrue(try here(road), "his line, on the Mac")
        XCTAssertTrue(try here(onPhone), "his line, on the phone")
        XCTAssertTrue(backup?.tasks.contains { $0.title == "Mine: find the screws" } == true, "his line, in the backup Undo saved")
    }

    /// The same for a whole task of his own, with its notes, that he put under one that came. (The backup has this one, as the
    /// Mac last knew it.)
    func testATaskOfHisPutUnderOneThatCameIsNotLostToUndoOnTheMac() async throws {
        let (mac, phone, road, onPhone, later) = try await pair()
        mac.context.insert(TaskItem(title: "Mine: the attic", notes: "A page of my own"))
        try mac.save()
        try await settle(mac, phone)
        XCTAssertTrue(TaskActions.makeSubtask(try onPhone.task("Mine: the attic"), of: try onPhone.task("Build the desk"), in: phone.context))
        try await phone.sync()
        try await Task.sleep(for: .milliseconds(20))
        try await road.undo()
        try await road.connectAndImport(later)
        try await settle(mac, phone)
        XCTAssertEqual(try road.fetch(TaskItem.self).filter { $0.title == "Mine: the attic" }.map(\.notes), ["A page of my own"], "on the Mac")
        XCTAssertEqual(try onPhone.fetch(TaskItem.self).filter { $0.title == "Mine: the attic" }.map(\.notes), ["A page of my own"], "on the phone")
    }

    /// A task of his own made on the phone in a Group that came, in iCloud and not fetched by the Mac: "a Group that holds
    /// something of yours stays". The Mac deletes the Group, the import makes another of its name, and his task is left in
    /// the Inbox on both.
    func testATaskMadeOnThePhoneKeepsItsGroupThroughUndoOnTheMac() async throws {
        let (mac, phone, road, onPhone, later) = try await pair()
        let home = try XCTUnwrap(try onPhone.fetch(Project.self).first { $0.name == "Home" })
        phone.context.insert(TaskItem(title: "Mine: sharpen the knives", project: home))
        try phone.save()
        try await phone.sync()
        try await Task.sleep(for: .milliseconds(20))
        try await road.undo()
        try await road.connectAndImport(later)
        try await settle(mac, phone)
        XCTAssertEqual(try road.task("Mine: sharpen the knives").project?.name, "Home", "on the Mac")
        XCTAssertEqual(try onPhone.task("Mine: sharpen the knives").project?.name, "Home", "on the phone")
    }
}
