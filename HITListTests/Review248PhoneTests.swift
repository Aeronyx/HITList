#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// The review of brief 248 on the iPhone: the dark behind quick add's card, which is a view of its own since round 46, and a task that
/// can't be saved.
@MainActor
final class Review248PhoneTests: XCTestCase {
    private var stage: PhoneListStage?

    override func tearDown() async throws {
        stage?.close()
        stage = nil
    }

    private func shades(_ stage: PhoneListStage) -> [UIView] {
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        return all(stage.window).filter { $0.backgroundColor == .black && !$0.isUserInteractionEnabled && type(of: $0) == UIView.self }
    }

    private func element(_ identifier: String, on stage: PhoneListStage) -> NSObject? {
        stage.element(under: stage.window) { $0.accessibilityIdentifierOfIt == identifier }
    }

    /// The card comes and goes again and again, with a task added and without: each time the screen is light again once it has gone.
    func testTheScreenIsLightAgainEachTimeTheCardHasGone() throws {
        let stage = try PhoneListStage(tasks: 6)
        self.stage = stage
        var dark: [Int] = [], undimmed: [Int] = []
        for round in 0..<24 {
            stage.popouts.openQuickAdd(.today)
            for _ in 0..<60 where stage.views(UITextView.self).isEmpty { stage.wait(0.05) }
            stage.wait(0.25)
            XCTAssertFalse(shades(stage).isEmpty, "the shade is a view of its own")
            if !shades(stage).contains(where: { $0.layer.opacity > 0 }) { undimmed.append(round) }
            let field = try XCTUnwrap(stage.views(UITextView.self).first, "the card's title")
            if round % 3 != 2 {
                field.insertText("Added in round \(round)")
                stage.wait(0.15)
                let pill = try XCTUnwrap(element("quickAddSave", on: stage), "the pill")
                XCTAssertTrue(pill.accessibilityActivate())
            } else {
                stage.popouts.beginClosingQuickAdd()
                stage.wait(0.3)
                stage.popouts.closeQuickAdd()
            }
            for _ in 0..<60 where stage.popouts.state.isQuickAddOpen { stage.wait(0.05) }
            XCTAssertFalse(stage.popouts.state.isQuickAddOpen)
            stage.wait(0.4)
            if shades(stage).contains(where: { $0.layer.opacity > 0 }) { dark.append(round) }
        }
        XCTAssertEqual(dark, [], "rounds after which the screen stayed dark")
        XCTAssertEqual(undimmed, [], "rounds in which it never grew dark")
        let added = try stage.context.fetch(FetchDescriptor<TaskItem>()).filter { $0.title.hasPrefix("Added in round") }
        XCTAssertEqual(added.count, 16, "each once")
        XCTAssertEqual(Set(added.map(\.title)).count, 16)
    }

    /// The pill pressed twice at once: one task.
    func testThePillPressedTwiceAddsOnce() throws {
        let stage = try PhoneListStage(tasks: 2)
        self.stage = stage
        for round in 0..<4 {
            stage.popouts.openQuickAdd(.today)
            for _ in 0..<60 where stage.views(UITextView.self).isEmpty { stage.wait(0.05) }
            stage.wait(0.2)
            let field = try XCTUnwrap(stage.views(UITextView.self).first)
            field.insertText("Twice \(round)")
            stage.wait(0.15)
            let pill = try XCTUnwrap(element("quickAddSave", on: stage))
            XCTAssertTrue(pill.accessibilityActivate())
            _ = pill.accessibilityActivate()
            _ = element("quickAddSave", on: stage)?.accessibilityActivate()
            stage.wait(1)
            let title = "Twice \(round)"
            XCTAssertEqual(try stage.context.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })), 1)
            XCTAssertFalse(stage.popouts.state.isQuickAddOpen)
        }
    }

    /// A full disk: the card stays, with its words and its arrow, and says why; pressed again with room, one task.
    func testATaskThatCannotBeSavedStaysInTheCard() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Review248Phone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "HITList.store")
        let container = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        let context = container.mainContext
        func sql(_ words: String) {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, words, nil, nil, nil), SQLITE_OK, words)
        }
        context.insert(TaskItem(title: "Kept"))
        try context.save()
        let suite = "review-248-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.rootViewController = UIHostingController(rootView: Color.gray.popoutHost(popouts, style: .phone).environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        Self.listen()
        func turn(_ seconds: TimeInterval) { let end = Date().addingTimeInterval(seconds); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) } }
        func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }
        turn(0.5)
        popouts.openQuickAdd(.inbox)
        for _ in 0..<60 where all(UITextView.self, in: window).isEmpty { turn(0.05) }
        turn(0.4)
        let field = try XCTUnwrap(all(UITextView.self, in: window).first)
        sql("create trigger no_insert before insert on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;")
        field.insertText("Buy milk")
        turn(0.3)
        let walker = Walker()
        let pill = try XCTUnwrap(walker.find("quickAddSave", under: window), "the pill")
        XCTAssertTrue(pill.accessibilityActivate())
        turn(0.8)
        XCTAssertTrue(popouts.state.isQuickAddOpen, "the card stays")
        XCTAssertFalse(popouts.state.isQuickAddClosing)
        XCTAssertEqual(all(UITextView.self, in: window).first?.text, "Buy milk")
        XCTAssertNotNil(QuickAddDraftStore.load(from: defaults), "and what it holds stays stored")
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Kept"])
        XCTAssertTrue(popouts.shadesTheScreen)
        sql("drop trigger no_insert;")
        let again = try XCTUnwrap(walker.find("quickAddSave", under: window), "the pill is an arrow again")
        XCTAssertTrue(again.accessibilityActivate())
        turn(1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted(), ["Buy milk", "Kept"])
        XCTAssertFalse(popouts.state.isQuickAddOpen)
        XCTAssertNil(QuickAddDraftStore.load(from: defaults))
        XCTAssertFalse(popouts.shadesTheScreen)
        Self.kept.append(container)
    }

    private static var kept: [ModelContainer] = []

    /// As `PhoneListStage` does: SwiftUI tells what VoiceOver would find only where something listens.
    private static func listen() {
        typealias SetEnabled = @convention(c) (Int32) -> Void
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let set = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(set, to: SetEnabled.self)(1)
    }

    private struct Walker {
        func find(_ identifier: String, under root: NSObject) -> NSObject? {
            func walk(_ object: NSObject, _ depth: Int) -> NSObject? {
                guard depth < 60 else { return nil }
                if object.accessibilityIdentifierOfIt == identifier { return object }
                var children = object.accessibilityElements as? [NSObject] ?? []
                if children.isEmpty {
                    let count = object.accessibilityElementCount()
                    if count != NSNotFound, count > 0 { children = (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject } }
                }
                if let view = object as? UIView { children += view.subviews }
                for child in children { if let found = walk(child, depth + 1) { return found } }
                return nil
            }
            return walk(root, 0)
        }
    }
}
#endif
