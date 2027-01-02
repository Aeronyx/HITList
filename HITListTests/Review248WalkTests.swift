#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// The review of brief 248: the whole Mac app with the engine on a pretend iCloud and another device beside it, pressed by chance: circles once
/// and twice, Undo, editors that are closed or replaced, tasks added, and changes that arrive meanwhile. At the end nothing is lost, nothing is
/// there twice, both devices and iCloud say the same, and no circle in the list stands filled.
@MainActor
final class Review248WalkTests: XCTestCase {
    private typealias Device = SyncEngineTwoDeviceTests.Device
    private var stage: MacListStage?
    private var devices: [Device] = []

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
        stage?.close()
        stage = nil
    }

    /// The app's own loop, turned while this test stands aside: in the middle of an asynchronous test no task of the main actor goes on.
    private func rest(_ seconds: TimeInterval) async {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat { try? await Task.sleep(for: .milliseconds(8)) } while ProcessInfo.processInfo.systemUptime < end
    }

    private struct Dice {
        var state: UInt64
        mutating func roll(_ n: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(max(1, n)))
        }
    }

    private func rows(_ stage: MacListStage) -> [(id: UUID, view: NSView)] {
        // With nothing left for today there is no list.
        guard !stage.views(NSTableView.self).isEmpty else { return [] }
        return (0..<stage.table.numberOfRows).compactMap { row in
            guard let view = stage.table.rowView(atRow: row, makeIfNecessary: false), view.numberOfColumns > 0, let cell = view.view(atColumn: 0) as? TaskTableCell,
                  case .row(let id)? = cell.line, stage.table.visibleRect.intersects(view.frame) else { return nil }
            return (id, view)
        }
    }

    private func press(_ view: NSView, on stage: MacListStage) { try? stage.check(view) }

    private func commandZ(on stage: MacListStage) {
        _ = stage.window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                                     windowNumber: stage.window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                                                     isARepeat: false, keyCode: 6)!)
    }

    /// How much of the place where a row's circle stands is covered.
    private func ink(_ view: NSView) -> Int {
        guard let layer = view.layer else { return 0 }
        let side = 50
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        if !layer.isGeometryFlipped { context.translateBy(x: 0, y: CGFloat(side) - layer.bounds.height) }
        context.translateBy(x: -12, y: 0)
        layer.render(in: context)
        var covered = 0
        for at in stride(from: 0, to: pixels.count, by: 4) {
            let light = Int(pixels[at]) + Int(pixels[at + 1]) + Int(pixels[at + 2]) // in a line of its own: Xcode 26 gives up on the sum inside a closure
            if light > 200 { covered += 1 }
        }
        return covered
    }

    private func walk(seed: UInt64, steps: Int, talks: Bool = false) async throws {
        let stage = try MacListStage(tasks: 14) { context in
            context.insert(TaskItem(title: "Daily one", dueDate: Calendar.current.startOfDay(for: Date()), recurrence: .daily))
        }
        self.stage = stage
        let cloud = FakeCloud(), mac = Device("Mac", cloud: cloud, container: stage.container), phone = Device("Phone", cloud: cloud)
        for device in [mac, phone] { device.engine.echo = { _ in } }
        devices = [mac, phone]
        await mac.start()
        try await mac.sync()
        await phone.start()
        try await phone.sync()
        let begun = ProcessInfo.processInfo.systemUptime
        func note(_ words: String) { if talks { print(String(format: "WALK %6.2f ", ProcessInfo.processInfo.systemUptime - begun) + words) } }
        func name(_ id: UUID) -> String { TaskActions.task(withID: id, in: stage.context).map { "\($0.title)\($0.isCompleted ? " (completed)" : "")" } ?? "gone" }
        var dice = Dice(state: seed), made: Set<String> = [], gone: Set<UUID> = [], all = Set(try stage.context.fetch(FetchDescriptor<TaskItem>()).map(\.id))
        for step in 0..<steps {
            let seen = rows(stage)
            switch dice.roll(12) {
            case 0, 1, 2, 3:
                guard !seen.isEmpty else { break }
                let row = seen[dice.roll(seen.count)]
                note("\(step) press \(name(row.id))")
                press(row.view, on: stage)
                if dice.roll(3) == 0 { press(row.view, on: stage); note("  twice") }
                note("  now \(name(row.id))")
            case 4:
                note("\(step) command Z")
                commandZ(on: stage)
            case 5, 6:
                guard !seen.isEmpty, let task = TaskActions.task(withID: seen[dice.roll(seen.count)].id, in: stage.context) else { break }
                note("\(step) open \(name(task.id))")
                stage.popouts.open(task)
                await rest(0.4)
                if let title = try? stage.title(), stage.popouts.task != nil {
                    let place = title.convert(title.bounds, to: nil)
                    EventLoop.click(NSPoint(x: place.minX - EditorMetrics.gap - EditorMetrics.iconColumn / 2, y: place.maxY - EditorMetrics.titleLine / 2), in: stage.window)
                }
                switch dice.roll(4) {
                case 0: stage.popouts.closeTask()
                case 1: if let other = seen.last.flatMap({ TaskActions.task(withID: $0.id, in: stage.context) }) { stage.popouts.open(other) }
                default: break
                }
                await rest(Double(dice.roll(5)) * 0.12)
                stage.popouts.closeAll()
            case 7, 8:
                let title = "Made \(step)"
                note("\(step) add \(title)")
                stage.popouts.openQuickAdd(.today)
                await rest(0.35)
                try stage.type(title)
                try stage.pressReturn()
                if dice.roll(2) == 0 { try stage.pressReturn() }
                made.insert(title)
                stage.popouts.closeAll()
            case 9:
                if let task = try phone.tasks().randomElementBy(&dice.state) { note("\(step) phone renames \(task.title)"); task.title += "·"; task.touch(); try phone.save() }
            case 10:
                if let task = try phone.tasks().randomElementBy(&dice.state) {
                    note("\(step) phone completes, opens or deletes \(task.title) \(task.isCompleted)")
                    if dice.roll(2) == 0 { gone.insert(task.id); phone.context.delete(task) } else { TaskActions.toggleCompletion(task, in: phone.context) }
                    try phone.save()
                }
            default:
                note("\(step) both sync")
                try await phone.sync()
                try await mac.sync()
            }
            if dice.roll(4) == 0 { note("   the Mac syncs"); try await mac.sync() }
            if dice.roll(3) == 0 { await rest(Double(dice.roll(6)) * 0.1) }
            all.formUnion(try stage.context.fetch(FetchDescriptor<TaskItem>()).map(\.id))
        }
        stage.popouts.closeAll()
        await rest(2)
        for _ in 0..<3 { try await mac.sync(); try await phone.sync() }
        await rest(1)
        let mine = try await mac.engine.store.records(), theirs = try await phone.engine.store.records()
        XCTAssertEqual(mine.count, theirs.count, "seed \(seed)")
        let byKey = Dictionary(uniqueKeysWithValues: theirs.map { ($0.key, $0) })
        for record in mine {
            XCTAssertTrue(RecordMerge.same(record, byKey[record.key]), "seed \(seed): \(record["title"].map { "\($0)" } ?? "") is another on the phone")
        }
        let tasks = try stage.context.fetch(FetchDescriptor<TaskItem>()), titles = tasks.map { $0.title.replacingOccurrences(of: "·", with: "") }
        XCTAssertEqual(titles.count, Set(titles).count, "seed \(seed): nothing twice: \(titles.sorted())")
        XCTAssertEqual(all.subtracting(tasks.map(\.id)).subtracting(gone), [], "seed \(seed): nothing gone that nobody deleted")
        for title in made where !titles.contains(title) {
            // One that was made here may have been deleted on the phone since.
            XCTAssertFalse(gone.isEmpty, "seed \(seed): \(title) was added and is nowhere")
        }
        // The list: what stands there is open, and its circle is a ring, as a row's that was never touched.
        if talks {
            for wait in [0.0, 1, 3, 6] {
                await rest(wait)
                for (id, view) in rows(stage) { note("after \(wait) s: \(name(id)) ink \(ink(view))") }
            }
        }
        let last = rows(stage), inks = last.map { ink($0.view) }.sorted()
        for (id, _) in last { XCTAssertEqual(tasks.first { $0.id == id }?.isCompleted, false, "seed \(seed): a completed task stands in Today") }
        if let least = inks.first, let most = inks.last { XCTAssertLessThan(most, least * 2 + 12, "seed \(seed): a circle is filled: \(inks)") }
        print("REVIEW248 walk \(seed): \(steps) steps, \(tasks.count) tasks, \(tasks.filter(\.isCompleted).count) completed, \(gone.count) deleted on the phone, \(made.count) made; rings \(inks)")
    }

    func testPressedByChance() async throws {
        // One of them, with every step told: TEST_RUNNER_REVIEW_SEED=4. (Half a minute each: the review took twenty, a release takes three.)
        let one = ProcessInfo.processInfo.environment["REVIEW_SEED"].flatMap(UInt64.init), first = ProcessInfo.processInfo.environment["REVIEW_FROM"].flatMap(UInt64.init) ?? 1
        for seed in one.map({ $0...$0 }) ?? first...max(first, TestDepth.of(1, whole: 3)) {
            try await walk(seed: seed, steps: 45, talks: one != nil)
            try await tearDown()
        }
    }
}

private extension Array {
    func randomElementBy(_ state: inout UInt64) -> Element? {
        guard !isEmpty else { return nil }
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return self[Int((state >> 33) % UInt64(count))]
    }
}
#endif
