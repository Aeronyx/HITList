import XCTest
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// The review of brief 248, the hint of a save (`SyncSaveHintObserver`): since round 46 a save that makes a row names its rows, where it said
/// "everything" before. Is anything a person does left out of it? A device with the whole engine, on a pretend iCloud; after each thing done
/// the brain is asked to look at everything, and must find no more waiting than the hints had told it.
@MainActor
final class Review248HintTests: XCTestCase {
    private typealias Device = SyncEngineTwoDeviceTests.Device
    private var cloud: FakeCloud!
    private var device: Device!
    private var hook: DayAnchoring.SaveHook?
    private var folder: URL?
    private static var kept: [ModelContainer] = []

    override func tearDown() async throws {
        hook?.stop()
        hook = nil
        await device?.engine.stop()
        if let device { Self.kept.append(device.container) }
        device = nil
        cloud = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    private struct Dice {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func roll(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
        mutating func one<T>(_ from: [T]) -> T? { from.isEmpty ? nil : from[roll(from.count)] }
    }

    private func start(onDisk: Bool, hookFirst: Bool) async throws {
        cloud = FakeCloud()
        let container: ModelContainer
        if onDisk {
            let folder = FileManager.default.temporaryDirectory.appending(path: "Review248-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.folder = folder
            container = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList.store"), useCloudKit: false).container
        } else {
            container = ModelContainerFactory.preview()
        }
        // Whoever is told first of a save that is about to be made: the days' anchoring, or sync.
        if hookFirst { hook = DayAnchoring.SaveHook(container: container) }
        device = Device("A", cloud: cloud, container: container)
        device.engine.echo = { _ in }
        await device.start()
        if !hookFirst { hook = DayAnchoring.SaveHook(container: container) }
        try await device.sync()
    }

    private var context: ModelContext { device.context }

    private func all<M: PersistentModel>(_ type: M.Type) -> [M] { (try? context.fetch(FetchDescriptor<M>())) ?? [] }

    /// One thing a person does, by the app's own actions. What it holds on to goes when it returns.
    private func act(_ dice: inout Dice, step: Int) throws -> String {
        let groups = ["Home", "Work", "Errands", "New \(step)"], labels = ["calls", "waiting", "fresh\(step)"]
        let tasks = all(TaskItem.self).filter { $0.parent == nil }
        switch dice.roll(20) {
        case 0, 1, 2, 3:
            var draft = QuickAddDraft(context: dice.roll(2) == 0 ? .today : .inbox, text: "Task \(step)")
            if dice.roll(2) == 0 { draft.text += " #\"\(dice.one(groups)!)\"" }
            for _ in 0..<dice.roll(3) { draft.text += " @\(dice.one(labels)!)" }
            if dice.roll(3) == 0 { draft.text += " every day" }
            if dice.roll(3) == 0 { draft.notes = "A note" }
            if dice.roll(3) == 0 { draft.reveal(.subtasks); draft.subtaskLines = ["one", "two"] }
            let names = all(Project.self).map(\.name)
            _ = try SeveralTasks.add([draft], parser: QuickAddParser(knownProjects: names, knownLabels: all(TaskLabel.self).map(\.name)), groups: names, in: context)
            return "quick add: \(draft.text)"
        case 4:
            let names = all(Project.self).map(\.name), text = (0..<4).map { "Line \(step).\($0) #\"\(groups[$0 % groups.count])\" @\(labels[$0 % labels.count])" }.joined(separator: "\n")
            let parser = QuickAddParser(knownProjects: names, knownLabels: [])
            guard let question = PastedQuestion(text, into: QuickAddDraft(context: .inbox), at: NSRange(location: 0, length: 0), parser: parser) else { return "nothing" }
            let added = try SeveralTasks.add(question.drafts, parser: parser, groups: names, in: context).added
            if dice.roll(2) == 0 { added.takeBack(in: context, shared: SharedRows(store: { nil })); return "several, taken back" }
            return "several"
        case 5, 6:
            guard let task = dice.one(tasks) else { return "nothing" }
            let record = Flipboard.completion(for: task)
            Flipboard.completeRow(task, in: context)
            if dice.roll(3) == 0 {
                if !Flipboard.undo(record, on: task, in: context), task.isCompleted { TaskActions.toggleCompletion(task, in: context) }
                return "completed and undone"
            }
            return "completed"
        case 7:
            guard let task = dice.one(tasks) else { return "nothing" }
            TaskActions.delete(task, in: context)
            return "deleted"
        case 8:
            guard let task = dice.one(tasks) else { return "nothing" }
            let deleted = Flipboard.delete(task, in: context)
            _ = Flipboard.restore(deleted, in: context)
            return "deleted and put back"
        case 9:
            guard let group = dice.one(all(Project.self)) else { return "nothing" }
            context.delete(group)
            // In the same save somebody makes a row, whom nobody holds.
            if dice.roll(2) == 0 { context.insert(TaskItem(title: "With the Group's end \(step)", dueDate: Calendar.current.startOfDay(for: Date()))) }
            try context.save()
            return "a Group deleted"
        case 10:
            guard let label = dice.one(all(TaskLabel.self)) else { return "nothing" }
            context.delete(label)
            if dice.roll(2) == 0 { context.insert(TaskItem(title: "With the label's end \(step)")) }
            try context.save()
            return "a label deleted"
        case 11:
            guard let task = dice.one(tasks) else { return "nothing" }
            TaskActions.setProject(dice.one(all(Project.self)), of: task, in: context)
            return "moved to a Group"
        case 12:
            guard let task = dice.one(tasks) else { return "nothing" }
            try TaskActions.addSubtask("Line \(step)", to: task, in: context)
            return "a sub-task"
        case 13:
            guard let task = dice.one(tasks), let under = dice.one(tasks), TaskActions.canNest(task, under: under) else { return "nothing" }
            TaskActions.makeSubtask(task, of: under, in: context)
            return "nested"
        case 14:
            // Labels from the label's own side, with a row that is made in the same save.
            guard let label = dice.one(all(TaskLabel.self)), let task = dice.one(tasks) else { return "nothing" }
            label.tasks = (label.tasks ?? []) + [task]
            context.insert(TaskItem(title: "Beside it \(step)"))
            try context.save()
            return "labeled from the label's side"
        case 15:
            // A Group's tasks set from the Group's side, with a row made in the same save. (Before 27 SwiftData itself ends the process over it now
            // and then, "Never access a full future backing data" in `Project.tasks`' setter. HITList sets a task's Group, never a Group's tasks.)
            guard #available(iOS 27, macOS 27, *), let group = dice.one(all(Project.self)), let task = dice.one(tasks) else { return "nothing" }
            group.tasks = (group.tasks ?? []).filter { $0.id != task.id } + [task]
            context.insert(TaskItem(title: "Beside the Group \(step)"))
            try context.save()
            return "put into a Group from the Group's side"
        case 16:
            let board = try Flipboard.createSwitchboard(name: "Board \(step)", cadence: .daily, in: context)
            _ = try Flipboard.createSwitch(title: "Switch \(step)", rule: .weekly, board: board, in: context)
            return "a Switchboard"
        case 17:
            guard let board = dice.one(all(Switchboard.self)) else { return "nothing" }
            Flipboard.deleteSwitchboard(board, deletingSwitches: dice.roll(2) == 0, in: context)
            return "a Switchboard deleted"
        case 18:
            guard !tasks.isEmpty else { return "nothing" }
            let some = Array(tasks.prefix(5))
            TaskActions.place(some, at: Dictionary(uniqueKeysWithValues: some.enumerated().map { ($1.id, 1_000_000 + step * 10 + $0) }), moved: some[0].id, in: context)
            return "sorted by hand"
        default:
            // A context of its own, as an intent's or the share sheet's would be.
            let other = ModelContext(device.container)
            let group = try other.fetch(FetchDescriptor<Project>()).first
            other.insert(TaskItem(title: "From elsewhere \(step)", dueDate: Calendar.current.startOfDay(for: Date()), project: group))
            try other.save()
            return "from another context"
        }
    }

    private func walk(seed: UInt64, steps: Int, onDisk: Bool, hookFirst: Bool) async throws {
        try await start(onDisk: onDisk, hookFirst: hookFirst)
        var dice = Dice(state: seed), everything = 0, named = 0
        let hints = Locked<[Set<SyncKey>?]>([])
        let observer = SyncSaveHintObserver(container: device.container, deletions: SyncDeletionLog(ledger: nil)) { keys in hints.mutate { $0.append(keys) } }
        defer { observer.stop() }
        var unnamed: [String: Int] = [:], before = 0
        for step in 0..<steps {
            let what = try autoreleasepool { try act(&dice, step: step) }
            let new = hints.value.dropFirst(before)
            before += new.count
            if new.contains(where: { $0 == nil }) { unnamed[what.components(separatedBy: ":")[0], default: 0] += 1 }
            await device.engine.settle()
            let told = await device.status.waiting
            await device.engine.core.localChanged(nil)
            let whole = await device.status.waiting
            XCTAssertEqual(told, whole, "seed \(seed), step \(step), \(what): the hints told of \(told) changes, and there are \(whole)")
            if dice.roll(3) == 0 { try await device.sync() }
        }
        for hint in hints.value { if hint == nil { everything += 1 } else { named += 1 } }
        print("REVIEW248 seed \(seed) disk \(onDisk) hookFirst \(hookFirst): \(named) saves named their rows, \(everything) said everything \(unnamed)")
        // At the end iCloud has what the device has.
        try await device.sync()
        let here = try await device.engine.store.records()
        let there = await cloud.records().filter { !$0.record.isDeleted && $0.key.type != "Meta" }
        XCTAssertEqual(Set(here.map(\.key)), Set(there.map(\.key)), "seed \(seed)")
        let byKey = Dictionary(uniqueKeysWithValues: there.map { ($0.key, $0.record) })
        for record in here {
            guard let other = byKey[record.key] else { continue }
            XCTAssertEqual(record["title"], other["title"])
            XCTAssertEqual(record["dueDate"], other["dueDate"], "seed \(seed) \(record.key)")
            XCTAssertEqual(record["isCompleted"], other["isCompleted"])
        }
    }

    func testNothingAPersonDoesIsLeftOutOfTheHint() async throws {
        for seed in UInt64(1)...TestDepth.of(6, whole: 30) {
            try await walk(seed: seed, steps: 45, onDisk: seed % 2 == 0, hookFirst: seed % 3 == 0)
            try await tearDown()
        }
    }

    // MARK: Saves that go wrong, or into one another

    /// A save that is refused (a full disk), taken back or left for the next one: what is there in the end is told of, and nothing twice.
    func testASaveThatIsRefusedAndTriedAgain() async throws {
        try await start(onDisk: true, hookFirst: true)
        let file = try XCTUnwrap(folder).appending(path: "HITList.store")
        func sql(_ words: String) {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, words, nil, nil, nil), SQLITE_OK, words)
        }
        func check(_ what: String, waiting: Int) async {
            await device.engine.settle()
            let told = await device.status.waiting
            await device.engine.core.localChanged(nil)
            let whole = await device.status.waiting
            XCTAssertEqual(told, whole, what)
            XCTAssertEqual(whole, waiting, what)
        }
        let kinds = ["insert", "update", "delete"]
        func refuse() { for kind in kinds { sql("create trigger no_\(kind) before \(kind) on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;") } }
        func allow() { for kind in kinds { sql("drop trigger no_\(kind);") } }
        let parser = QuickAddParser(knownProjects: [], knownLabels: [])
        func add(_ text: String) throws { _ = try SeveralTasks.add([QuickAddDraft(context: .today, text: text)], parser: parser, groups: [], in: context) }
        try add("Kept")
        try await device.sync()
        // Refused as it is added, and added once more with room.
        refuse()
        XCTAssertThrowsError(try add("Milk #Shop @buy"))
        await check("refused", waiting: 0)
        allow()
        try add("Milk #Shop @buy")
        await check("added with room", waiting: 3)
        XCTAssertEqual(all(TaskItem.self).filter { $0.title == "Milk" }.count, 1)
        try await device.sync()
        // Completed while nothing can be saved: it stays completed, unsaved, and goes with the next save that can.
        refuse()
        try autoreleasepool {
            let kept = try XCTUnwrap(all(TaskItem.self).first { $0.title == "Kept" })
            TaskActions.toggleCompletion(kept, in: context)
        }
        await check("completed and refused", waiting: 0)
        allow()
        try add("Later")
        await check("with the next save", waiting: 2)
        try await device.sync()
        // A deletion that is refused and made again.
        refuse()
        try autoreleasepool { TaskActions.delete(try XCTUnwrap(all(TaskItem.self).first { $0.title == "Later" }), in: context) }
        allow()
        try context.save()
        await check("deleted in the end", waiting: 1)
        try await device.sync()
        let alive = await cloud.records().filter { !$0.record.isDeleted && $0.key.type == "TaskItem" }.compactMap { $0.record["title"] }
        XCTAssertEqual(Set(alive), [.string("Kept"), .string("Milk")])
        let kept = await cloud.records().first { $0.record["title"] == .string("Kept") }
        XCTAssertEqual(kept?.record["isCompleted"], .bool(true))
    }

    /// Somebody who hears of a save before sync does saves something else in the same context at once, and somebody else in a context of their
    /// own: every row of all three is told of.
    func testSavesInsideOfASave() async throws {
        cloud = FakeCloud()
        let container = ModelContainerFactory.preview()
        var nested = 0
        // Told before the engine, which comes later.
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
            // The ledger's saves are told of too, on threads of their own.
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                guard let saving = note.object as? ModelContext, saving.container === container, saving === container.mainContext, nested < 3 else { return }
                nested += 1
                autoreleasepool { saving.insert(TaskItem(title: "Nested \(nested)")) }
                try? saving.save()
                let other = ModelContext(container)
                other.insert(TaskItem(title: "Nested elsewhere \(nested)"))
                try? other.save()
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        nested = 99
        device = Device("A", cloud: cloud, container: container)
        device.engine.echo = { _ in }
        await device.start()
        try await device.sync()
        for round in 0..<4 {
            nested = 0
            try autoreleasepool {
                let group = Project(name: "Group \(round)")
                context.insert(group)
                context.insert(TaskItem(title: "Outer \(round)", project: group))
                if round > 1, let first = all(TaskItem.self).first(where: { $0.title == "Outer 0" }) { context.delete(first) }
                try context.save()
            }
            await device.engine.settle()
            let told = await device.status.waiting
            await device.engine.core.localChanged(nil)
            let whole = await device.status.waiting
            XCTAssertEqual(told, whole, "round \(round)")
            XCTAssertGreaterThanOrEqual(whole, 8, "round \(round)")
            try await device.sync()
        }
        let here = try await device.engine.store.records(), there = await cloud.records().filter { !$0.record.isDeleted && $0.key.type != "Meta" }
        XCTAssertEqual(Set(here.map(\.key)), Set(there.map(\.key)))
    }

    /// Somebody who hears of a save after the hints do makes a row, and another was made and deleted in the same save: one too many taken down hid
    /// the one too few. The hint then says "everything". (HITList has nobody like that: `DayAnchoring` comes first, and only dates tasks.)
    func testARowMadeByALaterListenerIsNotLeftOut() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        let hints = Locked<[Set<SyncKey>?]>([])
        let observer = SyncSaveHintObserver(container: container, deletions: SyncDeletionLog(ledger: nil)) { keys in hints.mutate { $0.append(keys) } }
        defer { observer.stop() }
        var isAsked = true
        let later = NotificationCenter.default.addObserver(forName: ModelContext.willSave, object: context, queue: nil) { _ in
            MainActor.assumeIsolated {
                guard isAsked else { return }
                isAsked = false
                context.insert(TaskItem(title: "More"))
            }
        }
        defer { NotificationCenter.default.removeObserver(later) }
        let gone = TaskItem(title: "Gone")
        context.insert(gone)
        context.insert(TaskItem(title: "New"))
        context.delete(gone)
        try context.save()
        let here = Set(try context.fetch(FetchDescriptor<TaskItem>()).map { SyncSchema.key(SyncSchema.taskItem, id: $0.id) })
        XCTAssertEqual(here.count, 2)
        for hint in hints.value where hint != nil { XCTAssertTrue(hint!.isSuperset(of: here), "nothing is left out") }
        XCTAssertFalse(hints.value.isEmpty)
    }

    // MARK: Many at once

    /// A backup put back is one save of everything in it. Its hint names each row now, where it said "everything": the brain asks the store for
    /// so many thousand rows by their ids, in one question.
    func testThousandsOfRowsInOneSave() async throws {
        try await start(onDisk: true, hookFirst: true)
        let count = TestDepth.of(1_500, whole: 7_000)
        try autoreleasepool {
            let groups = (0..<8).map { Project(name: "Group \($0)", sortOrder: $0) }, labels = (0..<5).map { TaskLabel(name: "label \($0)") }
            groups.forEach(context.insert)
            labels.forEach(context.insert)
            for n in 0..<count { context.insert(TaskItem(title: "Task \(n)", project: groups[n % 8], labels: n % 3 == 0 ? [labels[n % 5]] : [])) }
            try context.save()
        }
        let clock = ContinuousClock()
        let byHint = await clock.measure { await device.engine.settle() }
        let status = await device.status
        let whole = await clock.measure { await device.engine.core.localChanged(nil) }
        print("REVIEW248 \(count) rows in one save: looked at by their names in \(byHint), everything in \(whole); hold \(String(describing: status.hold)), waiting \(status.waiting)")
        XCTAssertNil(status.hold)
        XCTAssertNil(status.lastError)
        XCTAssertEqual(status.waiting, count + 13)
        let after = await device.status.waiting
        XCTAssertEqual(after, status.waiting)
        try await device.sync()
        let there = await cloud.records().filter { $0.key.type == "TaskItem" }.count
        XCTAssertEqual(there, count)
    }
}
