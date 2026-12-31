import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 143, item 8: two whole devices in the app's own process, each the app's engine as it runs (`SyncEngine`: a
/// SwiftData container, `SwiftDataSyncStore` writing through its main context, a `SyncLedgerStore`, `SyncCore`, the
/// host), on one pretend iCloud (`FakeCloud`, each device a `FakeTransport`). Nothing waits on time: `settle()` sends
/// a marker down the engine's two streams, and a sync is the person's "sync now".
@MainActor
final class SyncEngineTwoDeviceTests: XCTestCase {
    /// One device: its store, its ledger, its board, its engine.
    @MainActor
    final class Device {
        let name: String
        let container: ModelContainer
        let ledger: SyncLedgerStore
        let board = SyncEngineBoard()
        let engine: SyncEngine
        let backups = Backups()
        var context: ModelContext { container.mainContext }
        var transport: FakeTransport { engine.transport as! FakeTransport }

        final class Backups: @unchecked Sendable {
            var reasons: [SyncRemovalReason] = []
            var fail = false
        }

        init(_ name: String, cloud: FakeCloud, container: ModelContainer = ModelContainerFactory.preview(),
             ledger: SyncLedgerStore = .inMemory(), storeURL: URL? = nil) {
            self.name = name
            self.container = container
            self.ledger = ledger
            let backups = self.backups
            engine = SyncEngine(container: container, ledger: ledger, storeURL: storeURL, board: board,
                                backUp: { reason in
                                    if backups.fail { throw CocoaError(.fileWriteUnknown) }
                                    backups.reasons.append(reason)
                                }) { ledger in FakeTransport(cloud: cloud, device: name, state: ledger) }
            engine.echo = { line in print("[\(name)] \(line)") }
        }

        func start() async {
            await engine.start()
            await engine.settle()
        }

        /// The person's "sync now", with everything the save hints and the brain said handled before and after.
        func sync() async throws {
            await engine.settle()
            try await engine.core.syncNow()
            await engine.settle()
        }

        func save() throws { try context.save() }

        func tasks() throws -> [TaskItem] {
            try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)]))
        }

        func task(_ id: UUID) throws -> TaskItem? {
            try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
        }

        var status: SyncStatus { get async { await engine.core.status } }
    }

    private var cloud: FakeCloud!
    private var devices: [Device] = []

    /// A deletion the person asked for, however large (Undo last import, a Group with its tasks), is so many
    /// deletions taken down as they were saved: they go, and nobody is asked anything. (The first engine read absence
    /// as deletion, had to guard that with numbers, and needed the app to vouch for a bulk deletion.)
    func testABulkDeletionThePersonAskedForSimplyGoes() async throws {
        let device = Device("A", cloud: cloud)
        devices.append(device)
        await device.start()
        var made: [TaskItem] = []
        for i in 0..<30 {
            let task = TaskItem(title: "Imported \(i)")
            device.context.insert(task)
            made.append(task)
        }
        try device.save()
        try await device.sync()

        for task in made.prefix(25) { device.context.delete(task) }
        try device.save()
        try await device.sync()
        let after = await device.status
        XCTAssertNil(after.hold, "the person deleted them: nothing to ask")
        XCTAssertEqual(after.waiting, 0, "the 25 markers went")
        XCTAssertEqual(try device.tasks().count, 5)
        let tasks = await cloud.records().filter { $0.key.type == "TaskItem" }
        XCTAssertEqual(tasks.filter { $0.record.isDeleted }.count, 25)
        XCTAssertEqual(tasks.filter { !$0.record.isDeleted }.count, 5)
    }

    /// Rows that are gone with no deletion taken down (here: deleted while nothing was watching the saves, as a store
    /// that lost them would look) are not deletions. Nothing is deleted in iCloud, nobody is asked, and at the next
    /// launch everything iCloud holds comes back.
    func testRowsGoneWithNoDeletionTakenDownComeBackAndNothingIsDeletedInICloud() async throws {
        let container = ModelContainerFactory.preview()
        let ledger = SyncLedgerStore.inMemory()
        let first = Device("A", cloud: cloud, container: container, ledger: ledger)
        devices.append(first)
        await first.start()
        for i in 0..<20 { first.context.insert(TaskItem(title: "Task \(i)")) }
        try first.save()
        try await first.sync()
        await first.engine.stop()

        // The app is not running the engine: nothing takes these down.
        for task in try first.tasks() { first.context.delete(task) }
        try first.save()
        XCTAssertEqual(try first.tasks().count, 0, "setup: the store reads empty")

        let again = Device("A", cloud: cloud, container: container, ledger: ledger)
        devices.append(again)
        await again.start()
        try await again.sync()
        try await again.sync()
        let after = await again.status
        XCTAssertNil(after.hold, "nobody is asked anything")
        XCTAssertEqual(after.waiting, 0)
        XCTAssertEqual(try again.tasks().count, 20, "everything iCloud held is back on the device")
        let markers = await cloud.records().filter { $0.record.isDeleted }.count
        XCTAssertEqual(markers, 0, "and nothing was deleted in iCloud")
    }

    override func setUp() async throws {
        cloud = FakeCloud()
        devices = []
    }

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
        cloud = nil
    }

    private func device(_ name: String, container: ModelContainer = ModelContainerFactory.preview(),
                        ledger: SyncLedgerStore = .inMemory(), storeURL: URL? = nil) async -> Device {
        let device = Device(name, cloud: cloud, container: container, ledger: ledger, storeURL: storeURL)
        devices.append(device)
        await device.start()
        return device
    }

    /// A task with a Group, a label and two sub-tasks, made on `device` and saved.
    @discardableResult
    private func makeErrand(on device: Device) throws -> TaskItem {
        let home = Project(name: "Home")
        let errand = TaskLabel(name: "errand")
        device.context.insert(home)
        device.context.insert(errand)
        let task = TaskItem(title: "Buy milk", priority: 2, project: home, labels: [errand])
        device.context.insert(task)
        for (index, title) in ["Oat", "Whole"].enumerated() {
            let sub = TaskItem(title: title, project: home)
            sub.sortOrder = index
            device.context.insert(sub)
            sub.parent = task
        }
        try device.save()
        return task
    }

    // MARK: - What one device makes, the other has

    func testATaskMadeOnOneAppearsOnTheOtherWithItsGroupLabelsAndSubtasks() async throws {
        let a = await device("A"), b = await device("B")
        let made = try makeErrand(on: a)
        try await a.sync()
        try await b.sync()

        let there = try XCTUnwrap(try b.task(made.id))
        XCTAssertEqual(there.title, "Buy milk")
        XCTAssertEqual(there.priority, 2)
        XCTAssertEqual(there.project?.name, "Home")
        XCTAssertEqual(there.project?.id, made.project?.id)
        XCTAssertEqual((there.labels ?? []).map(\.name), ["errand"])
        XCTAssertEqual((there.subtasks ?? []).map(\.title).sorted(), ["Oat", "Whole"])
        XCTAssertTrue((there.subtasks ?? []).allSatisfy { $0.project?.id == made.project?.id })
        XCTAssertEqual(try b.tasks().count, 3)
        let statusA = await a.status, statusB = await b.status
        XCTAssertTrue(statusA.isSynced, "\(statusA)")
        XCTAssertTrue(statusB.isSynced, "\(statusB)")
        XCTAssertEqual(b.board.status, statusB, "the board shows the brain's status")
    }

    func testAnEditOnEachSideOfDifferentFieldsBothSurvive() async throws {
        let a = await device("A"), b = await device("B")
        let made = try makeErrand(on: a)
        try await a.sync()
        try await b.sync()

        let onA = try XCTUnwrap(try a.task(made.id))
        onA.title = "Buy oat milk"
        onA.touch()
        try a.save()
        let onB = try XCTUnwrap(try b.task(made.id))
        onB.notes = "From the corner shop"
        onB.touch()
        try b.save()

        try await a.sync()
        try await b.sync()
        try await a.sync()
        for device in [a, b] {
            let task = try XCTUnwrap(try device.task(made.id))
            XCTAssertEqual(task.title, "Buy oat milk", device.name)
            XCTAssertEqual(task.notes, "From the corner shop", device.name)
        }
        let quiet = await cloud.lastChange
        try await a.sync()
        try await b.sync()
        let after = await cloud.lastChange
        XCTAssertEqual(after, quiet, "I7: nothing more is sent once both agree")
    }

    func testADeletionOnOneIsGoneOnTheOtherSubtasksWithIt() async throws {
        let a = await device("A"), b = await device("B")
        let made = try makeErrand(on: a)
        try await a.sync()
        try await b.sync()
        XCTAssertEqual(try b.tasks().count, 3)

        TaskActions.delete(try XCTUnwrap(try a.task(made.id)), in: a.context)
        try await a.sync()
        try await b.sync()
        XCTAssertNil(try b.task(made.id))
        XCTAssertEqual(try b.tasks().count, 0, "its sub-tasks went with it")
        let marker = await cloud.record(SyncSchema.key(SyncSchema.taskItem, id: made.id))
        XCTAssertEqual(marker?.record.isDeleted, true, "a marker stays in iCloud")
    }

    /// Section 8 of `dev/SYNC-ENGINE.md` with the app's own actions and SwiftData's own cascade (round 45, found by the review of
    /// brief 247). The phone, away, deletes a task; the Mac then renames one of its lines and moves another task under it. What
    /// was changed after the deletion stays, on both, whichever of the two is in iCloud first, and what nobody touched goes.
    /// (With the Mac first, the usual order, both were deleted everywhere, the other task among them.)
    func testWhatIsChangedUnderATaskAfterItWasDeletedElsewhereStaysWhicheverIsInICloudFirst() async throws {
        for macIsFirst in [false, true] {
            cloud = FakeCloud()
            let phone = await device("Phone"), mac = await device("Mac")
            let errand = try makeErrand(on: phone), errandID = errand.id
            let own = TaskItem(title: "Water the plants")
            let ownID = own.id
            phone.context.insert(own)
            try phone.save()
            try await phone.sync()
            try await mac.sync()

            TaskActions.delete(errand, in: phone.context)
            await phone.engine.settle() // taken down, and not sent: the phone is away
            try await Task.sleep(for: .milliseconds(5))
            let there = try XCTUnwrap(try mac.task(errandID))
            let line = try XCTUnwrap((there.subtasks ?? []).first { $0.title == "Oat" })
            line.title = "Oat, two bottles"
            line.touch()
            XCTAssertTrue(TaskActions.makeSubtask(try XCTUnwrap(try mac.task(ownID)), of: there, in: mac.context))
            try mac.save()

            for device in macIsFirst ? [mac, phone, mac, phone] : [phone, mac, phone, mac] { try await device.sync() }
            for device in [phone, mac] {
                let left = try device.tasks()
                XCTAssertEqual(left.map(\.title), ["Oat, two bottles", "Water the plants"], "\(device.name), the Mac first: \(macIsFirst)")
                XCTAssertTrue(left.allSatisfy { $0.parent == nil }, "tasks of their own on \(device.name), the Mac first: \(macIsFirst)")
                let status = await device.status
                XCTAssertTrue(status.isSynced, "\(device.name): \(status)")
            }
            let quiet = await cloud.lastChange
            try await phone.sync()
            try await mac.sync()
            let after = await cloud.lastChange
            XCTAssertEqual(after, quiet, "I7: nothing more is sent once both agree")
        }
    }

    func testAnUndoOfADeletedSwitchComesBackEverywhere() async throws {
        let a = await device("A"), b = await device("B")
        let floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, in: a.context)
        try await a.sync()
        try await b.sync()
        XCTAssertNotNil(try b.task(floss.id))

        let deleted = Flipboard.delete(floss, in: a.context)
        try await a.sync()
        try await b.sync()
        XCTAssertNil(try b.task(floss.id), "deleted there")

        let back = try XCTUnwrap(Flipboard.restore(deleted, in: a.context))
        XCTAssertEqual(back.id, floss.id)
        try await a.sync()
        try await b.sync()
        let there = try XCTUnwrap(try b.task(floss.id), "the undo beats the deletion it undoes")
        XCTAssertEqual(there.title, "Floss")
        XCTAssertEqual((there.labels ?? []).map(\.name), (back.labels ?? []).map(\.name), "with its flipboard label")
    }

    func testAnEditInTheMainContextWhileAFetchIsWrittenIsNotLost() async throws {
        let a = await device("A"), b = await device("B")
        let made = try makeErrand(on: a)
        try await a.sync()
        try await b.sync()

        let onA = try XCTUnwrap(try a.task(made.id))
        onA.notes = "Two litres"
        onA.touch()
        try a.save()
        try await a.sync()

        // On B the person is typing a new title, not saved yet, when A's change arrives.
        let onB = try XCTUnwrap(try b.task(made.id))
        onB.title = "Buy milk and bread"
        onB.touch()
        try await b.sync()
        XCTAssertEqual(onB.title, "Buy milk and bread", "the fetch never writes over an unsaved edit")
        try b.save()
        // B's merged version goes after its conflict is settled (a send later on the fake), then A fetches it.
        try await b.sync()
        try await b.sync()
        try await a.sync()
        for device in [a, b] {
            let task = try XCTUnwrap(try device.task(made.id))
            XCTAssertEqual(task.title, "Buy milk and bread", device.name)
            XCTAssertEqual(task.notes, "Two litres", device.name)
        }
    }

    // MARK: - A first sync of two stores that already hold the same things

    func testAFirstSyncOfTwoStoresHoldingTheSame500ItemsDoublesNothingAndSendsNothingTwice() async throws {
        let ids = (0..<500).map { _ in UUID() }
        let stamp = Date(timeIntervalSince1970: 1_763_200_000)
        func seed(_ container: ModelContainer) throws {
            let context = container.mainContext
            for (index, id) in ids.enumerated() {
                let task = TaskItem(title: "Task \(index)", priority: 1 + index % 4)
                task.id = id
                task.sortOrder = index
                task.createdAt = stamp
                task.updatedAt = stamp
                context.insert(task)
            }
            try context.save()
        }
        let storeA = ModelContainerFactory.preview(), storeB = ModelContainerFactory.preview()
        try seed(storeA)
        try seed(storeB)

        let a = await device("A", container: storeA)
        try await a.sync()
        let sentByA = await cloud.acceptedSaves
        XCTAssertEqual(sentByA, 501, "the 500 and the format's record")

        let b = await device("B", container: storeB)
        try await b.sync()
        let afterB = await cloud.acceptedSaves
        XCTAssertEqual(afterB, sentByA, "B found every item already there: nothing sent")
        XCTAssertEqual(try b.tasks().count, 500, "nothing doubled")
        XCTAssertEqual(try a.tasks().count, 500)
        let records = await cloud.records()
        XCTAssertEqual(records.count, 501)
        let statusB = await b.status
        XCTAssertTrue(statusB.isSynced, "\(statusB)")
        XCTAssertEqual(statusB.waiting, 0)
    }

    // MARK: - The account

    /// Brief 165: a sign-out removes nothing. B keeps every item and changes one while signed out; A changes another
    /// field meanwhile; at B's sign-in to the same account both changes are on both devices.
    func testASignOutKeepsEverythingAndASignInCarriesOnWithWhatChangedOnBothSides() async throws {
        let a = await device("A"), b = await device("B")
        let made = try makeErrand(on: a)
        try await a.sync()
        try await b.sync()
        XCTAssertEqual(try b.tasks().count, 3)

        await cloud.setAccount(nil, for: "B")
        await b.transport.noticeChanges()
        await b.engine.settle()
        XCTAssertEqual(b.backups.reasons, [], "nothing removed, no backup")
        XCTAssertEqual(try b.tasks().count, 3, "every item stays on the device")
        let held = await b.status
        XCTAssertEqual(held.hold, .noAccount)
        XCTAssertEqual(b.board.status?.hold, .noAccount)

        let onB = try XCTUnwrap(try b.task(made.id))
        onB.title = "Buy oat milk"
        onB.touch()
        try b.save()
        await b.engine.settle()
        let waiting = await b.status
        XCTAssertEqual(waiting.waiting, 1, "the change made signed out waits and is counted")
        let onA = try XCTUnwrap(try a.task(made.id))
        onA.notes = "From the corner shop"
        onA.touch()
        try a.save()
        try await a.sync()

        await cloud.setAccount(FakeCloud.defaultAccount, for: "B")
        await b.transport.noticeChanges()
        try await b.sync()
        try await b.sync()
        try await a.sync()
        for device in [a, b] {
            let task = try XCTUnwrap(try device.task(made.id), device.name)
            XCTAssertEqual(task.title, "Buy oat milk", device.name)
            XCTAssertEqual(task.notes, "From the corner shop", device.name)
            XCTAssertEqual(try device.tasks().count, 3, device.name)
        }
        let status = await b.status
        XCTAssertTrue(status.isSynced, "\(status)")
    }

    /// A sign-out, then another account: the switch. The backup comes first and every item leaves after it; nothing
    /// of the first account's reaches the second's iCloud.
    func testASignInToAnotherAccountAfterASignOutBacksUpThenRemovesEverything() async throws {
        let a = await device("A"), b = await device("B")
        try makeErrand(on: a)
        try await a.sync()
        try await b.sync()
        await cloud.setAccount(nil, for: "B")
        await b.transport.noticeChanges()
        await b.engine.settle()
        b.context.insert(TaskItem(title: "Made signed out"))
        try b.save()
        await b.engine.settle()

        await cloud.setAccount("other", for: "B")
        await b.transport.noticeChanges()
        try await b.sync()
        XCTAssertEqual(b.backups.reasons, [.accountSwitched], "the backup before anything left")
        XCTAssertEqual(try b.tasks().count, 0, "every item of the first account left, the one made signed out too")
        let other = await cloud.records(account: "other").filter { $0.key.type == "TaskItem" }
        XCTAssertEqual(other.count, 0, "nothing of the first account reached the other")
    }

    // MARK: - Reset local cache

    func testResetLocalCacheForgetsTheLedgerWithTheStoreAndFetchesEverythingAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SyncEngineReset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storeURL = folder.appending(path: "HITList-reset.store")
        let ledgerURL = SyncLedgerStore.url(forStoreAt: storeURL)
        func open() throws -> ModelContainer {
            let schema = HITListSchema.schema
            let config = ModelConfiguration("HITList", schema: schema, url: storeURL, cloudKitDatabase: .none)
            return try ModelContainer(for: schema, migrationPlan: HITListMigrationPlan.self, configurations: [config])
        }

        let a = await device("A")
        let made = try makeErrand(on: a)
        try await a.sync()

        // B on a file: it fetches everything, and its ledger is bound to its store file.
        var first: ModelContainer? = try open()
        let b = try await device("B", container: first!, ledger: SyncLedgerStore.open(at: ledgerURL), storeURL: storeURL)
        try await b.sync()
        XCTAssertEqual(try b.tasks().count, 3)
        let identity = try XCTUnwrap(SyncLedgerStore.storeIdentity(at: storeURL))
        let bound = try await b.ledger.fact(SyncLedgerStore.storeFact).flatMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(bound, identity)
        await b.engine.stop()
        devices.removeAll { $0 === b }
        first = nil

        // Reset local cache: the store moved aside as today (`ModelContainerFactory.trashStore`), a new one opened.
        XCTAssertNotNil(try ModelContainerFactory.trashStore(at: storeURL, into: folder.appending(path: "Trash")))
        let fresh = try open()
        let newIdentity = try XCTUnwrap(SyncLedgerStore.storeIdentity(at: storeURL))
        XCTAssertNotEqual(newIdentity, identity, "a new file is a new store")
        let saves = await cloud.acceptedSaves

        let again = try await device("B", container: fresh, ledger: SyncLedgerStore.open(at: ledgerURL), storeURL: storeURL)
        let rebound = try await again.ledger.fact(SyncLedgerStore.storeFact).flatMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(rebound, newIdentity, "the ledger was forgotten and bound to the new file")
        try await again.sync()
        XCTAssertNotNil(try again.task(made.id), "everything fetched again into the empty store")
        XCTAssertEqual(try again.tasks().count, 3)
        let savesAfter = await cloud.acceptedSaves
        XCTAssertEqual(savesAfter, saves, "nothing was deleted or sent: the empty store was not read as deletions")
    }

    // MARK: - The default filters (the review's finding 11)

    func testADefaultFilterDeletedOrEditedOnOneDeviceStaysSoWhenANewDeviceSeedsItsOwn() async throws {
        let suiteA = "SyncEngineSeedA-\(UUID().uuidString)", suiteB = "SyncEngineSeedB-\(UUID().uuidString)"
        let defaultsA = try XCTUnwrap(UserDefaults(suiteName: suiteA)), defaultsB = try XCTUnwrap(UserDefaults(suiteName: suiteB))
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }
        func filters(_ device: Device) throws -> [String: String] {
            let all = try device.context.fetch(FetchDescriptor<SavedFilter>())
            return Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.query) })
        }

        let storeA = ModelContainerFactory.preview()
        TaskActions.seedDefaultsIfNeeded(in: storeA.mainContext, defaults: defaultsA, engine: .own)
        let a = await device("A", container: storeA)
        try await a.sync()
        let seeded = try a.context.fetch(FetchDescriptor<SavedFilter>())
        XCTAssertEqual(seeded.count, 4)
        XCTAssertTrue(seeded.allSatisfy { $0.updatedAt == TaskActions.engineSeedDate && $0.createdAt == TaskActions.engineSeedDate })

        // On A the person deletes "Waiting" and edits "Focus".
        let waiting = try XCTUnwrap(seeded.first { $0.name == "Waiting" })
        a.context.delete(waiting)
        let focus = try XCTUnwrap(seeded.first { $0.name == "Focus" })
        focus.query = "p1 & today"
        focus.touch()
        try a.save()
        try await a.sync()

        // B is new and seeds its own, then syncs.
        let storeB = ModelContainerFactory.preview()
        TaskActions.seedDefaultsIfNeeded(in: storeB.mainContext, defaults: defaultsB, engine: .own)
        let b = await device("B", container: storeB)
        try await b.sync()
        try await a.sync()
        try await b.sync()

        for device in [a, b] {
            let names = try filters(device)
            XCTAssertNil(names["Waiting"], "\(device.name): the deletion stands against a fresh seed")
            XCTAssertEqual(names["Focus"], "p1 & today", "\(device.name): the edit stands against a fresh seed")
            XCTAssertEqual(names.count, 3, device.name)
        }
    }

    // MARK: - Rows that share an id

    func testRowsThatShareAnIdAreMergedBeforeTheEngineStarts() async throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        let id = UUID()
        let old = TaskItem(title: "Old copy")
        old.id = id
        old.updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let new = TaskItem(title: "New copy")
        new.id = id
        context.insert(old)
        context.insert(new)
        let sub = TaskItem(title: "Under the old copy")
        context.insert(sub)
        sub.parent = old
        try context.save()

        let a = await device("A", container: container)
        try await a.sync()
        let rows = try a.context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id }))
        XCTAssertEqual(rows.map(\.title), ["New copy"], "the copy changed last stays")
        XCTAssertEqual((rows.first?.subtasks ?? []).map(\.title), ["Under the old copy"], "its sub-task lost nothing")
        let status = await a.status
        XCTAssertTrue(status.isSynced, "\(status)")
    }

    /// Both of brief 201's reviewers found nothing that fails if `SyncEngine.start`'s own merge is taken out: the hold's
    /// merge does the same a moment later. Since item 1 that merge is the one a moved store relies on, so it is held:
    /// the brain never holds `duplicates` for a pair the start can merge, and nothing is said of one.
    func testTheStartMergesAPairBeforeTheBrainReadsSoNoDuplicatesHoldIsShown() async throws {
        let container = ModelContainerFactory.preview()
        let id = UUID()
        for title in ["One", "Two"] {
            let row = TaskItem(title: title)
            row.id = id
            container.mainContext.insert(row)
        }
        try container.mainContext.save()
        @MainActor final class Holds { var seen: [SyncHold] = [] }
        let holds = Holds()
        let a = Device("A", cloud: cloud, container: container)
        devices.append(a)
        let board = a.board
        let observer = NotificationCenter.default.addObserver(forName: SyncEngineBoard.statusChanged, object: board,
                                                              queue: nil) { _ in
            MainActor.assumeIsolated { if let hold = board.status?.hold { holds.seen.append(hold) } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        await a.start()
        try await a.sync()
        XCTAssertEqual(holds.seen, [], "the start merged the pair before the brain read the store")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })), 1)
        let status = await a.status
        XCTAssertTrue(status.isSynced, "\(status)")
    }

    /// Brief 201's first review (finding 4): since item 1 a pair of rows that share an id is merged only at the engine's
    /// start. A store whose merge cannot be saved holds `duplicates`, whose words said "HITList merges them, then sync
    /// starts again by itself", untrue once the merge the hold asks for has failed too (the second in the launch).
    /// They now say what is so; nothing is deleted.
    func testAMergeThatFailsAgainSaysSoAndDeletesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SyncEngineUnmerged-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "HITList-unmerged.store")
        let schema = HITListSchema.schema
        let id = UUID()
        do {
            let writable = try ModelContainer(for: schema, migrationPlan: HITListMigrationPlan.self, configurations: [
                ModelConfiguration("HITList", schema: schema, url: url, cloudKitDatabase: .none)])
            for title in ["One", "Two"] {
                let row = TaskItem(title: title)
                row.id = id
                writable.mainContext.insert(row)
            }
            try writable.mainContext.save()
        }
        // The same file, opened so that no save lands: the merge before the start and the one the hold asks for fail.
        let readOnly = try ModelContainer(for: schema, migrationPlan: HITListMigrationPlan.self, configurations: [
            ModelConfiguration("HITList", schema: schema, url: url, allowsSave: false, cloudKitDatabase: .none)])
        let a = await device("A", container: readOnly)
        let key = SyncSchema.key(SyncSchema.taskItem, id: id)
        let status = await a.status
        XCTAssertEqual(status.hold, .duplicates([key]), "\(status)")
        XCTAssertEqual(a.engine.unmerged.count, 1, "the merge failed again: the words must say so")
        XCTAssertEqual(try ModelContext(readOnly).fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })), 2,
                       "nothing deleted: the store still holds both rows")
        let hold = try XCTUnwrap(status.hold)
        let note = SyncEngineWords.holdNote(hold, unmerged: a.engine.unmerged.count)
        XCTAssertEqual(note, "HITList couldn't merge 1 item that has more than one copy on this device. Nothing is lost, "
                       + "and nothing syncs until they're merged; HITList tries again the next time it opens. Send the sync "
                       + "log to get help.")
        XCTAssertFalse(note.contains("starts again by itself"))
        XCTAssertEqual(SyncEngineWords.holdTitle(hold, unmerged: a.engine.unmerged.count), "Couldn't tidy up")
        XCTAssertEqual(SyncEngineWords.holdNote(hold), "Nothing to do: HITList merges them, then sync starts again by itself.",
                       "while the merge is still to come, as before")
        XCTAssertEqual(SyncEngineWords.holdTitle(hold), "Tidying up")
        // Three rows may share an id: "two copies" was untrue then (brief 201, round 2b).
        XCTAssertTrue(SyncEngineWords.unmergedNote(3).contains("3 items that have more than one copy"))
        XCTAssertFalse(SyncEngineWords.unmergedNote(3).contains("two copies"))
    }

    /// Round 39, brief 201 (the lose-data review's finding 1): the move never merges rows that share an id while the
    /// mirror runs. Two devices each hold the same pair of rows of one task, each listing a different one as the copy
    /// changed last (an Import JSON of one backup on both, with a later edit on each). The move leaves both rows on
    /// both devices; each engine merges its pair at its start, with the mirror off, and the two survivors, different
    /// on each device, meet in iCloud as one record: the task is on both devices, the same, and deleted nowhere. (Two
    /// survivors with one stamp settle the same way, to the copy iCloud held first: core's
    /// `testTwoDevicesThatKeptDifferentRowsOfOneItemSettleAsOneAndDeleteNothing`.)
    func testAPairOfRowsThatShareAnIdMovesWholeAndTheEnginesMergeKeepsTheTaskOnBothDevices() async throws {
        let suite = "SyncEngineMovePair-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let made = Date(timeIntervalSince1970: 1_790_000_000)
        func pair(on container: ModelContainer, newer: String, by seconds: TimeInterval) throws {
            for title in ["Row one", "Row two"] {
                let row = TaskItem(title: title)
                row.id = id
                row.createdAt = made
                row.updatedAt = title == newer ? made.addingTimeInterval(seconds) : made
                container.mainContext.insert(row)
            }
            try container.mainContext.save()
        }
        func rows(_ container: ModelContainer) throws -> [TaskItem] {
            try container.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id }))
        }
        let phone = ModelContainerFactory.preview(), mac = ModelContainerFactory.preview()
        try pair(on: phone, newer: "Row one", by: 60)
        try pair(on: mac, newer: "Row two", by: 120)

        // The move, on each device, on the mirror: a backup, the preference. Nothing merged, nothing deleted.
        for (store, container) in [("HITList-t201a.store", phone), ("HITList-t201b.store", mac)] {
            try await SyncEngine.move(to: .own, container: container, storeName: store, defaults: defaults, current: .mirror,
                                      backUp: { _ in nil }, relaunch: false)
            XCTAssertEqual(try rows(container).count, 2, "\(store): the move leaves both rows on the mirror")
        }

        // Each device's first launch on the new sync: its engine merges the pair before its brain reads the store,
        // and its launch syncs. The phone first, into an empty iCloud: it keeps, and sends, the row it holds newer.
        let a = await device("phone", container: phone)
        XCTAssertEqual(try rows(phone).map(\.title), ["Row one"], "the phone keeps the row it holds as changed last")
        try await a.sync()
        // The Mac keeps the other row, changed later still: it meets the phone's in iCloud and wins, whole (M5).
        let b = await device("mac", container: mac)
        for _ in 0..<2 {
            try await b.sync()
            try await a.sync()
        }
        let onPhone = try rows(phone), onMac = try rows(mac)
        XCTAssertEqual(onPhone.count, 1)
        XCTAssertEqual(onMac.count, 1)
        XCTAssertEqual(onMac.first?.title, "Row two", "the Mac's own survivor, the copy changed last")
        XCTAssertEqual(onPhone.first?.title, onMac.first?.title, "both devices end with the same task")
        let key = SyncSchema.key(SyncSchema.taskItem, id: id)
        let held = await cloud.records().filter { $0.key == key }
        XCTAssertEqual(held.count, 1)
        XCTAssertEqual(held.first?.record.isDeleted, false, "the task is deleted nowhere: no marker in iCloud")
        XCTAssertEqual(held.first?.record["title"], .string(onPhone.first?.title ?? ""))
        for device in [a, b] {
            let status = await device.status
            XCTAssertTrue(status.isSynced, "\(device.name): \(status)")
        }
    }
}
