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

    /// The card's pill, once it is there: on a slow machine the words it takes to become one are drawn a while after they are typed.
    private func thePill(on stage: PhoneListStage) throws -> NSObject {
        // (On iOS 26 the walk through this stage's accessibility does not come to the card, whose pill is found in a window of its own.)
        guard #available(iOS 27, *) else { throw XCTSkip("no way to the pill here before iOS 27") }
        for _ in 0..<80 where element("quickAddSave", on: stage) == nil { stage.wait(0.05) }
        return try XCTUnwrap(element("quickAddSave", on: stage), "the pill")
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
                let pill = try thePill(on: stage)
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

    /// The dark is told of once, where the card itself is told of twice (`PopoutController.update`, round 44's fault: a view that draws in the
    /// middle of a change keeps what was before it). Changed beside other changes, with a motion and without, it follows each time.
    func testTheShadeFollowsAmongOtherChanges() throws {
        let stage = try PhoneListStage(tasks: 6)
        self.stage = stage
        let popouts = try XCTUnwrap(stage.popouts)
        var wrong: [String] = []
        func isDark() -> Bool { shades(stage).contains { $0.layer.opacity > 0 } }
        for round in 0..<60 {
            // Something else of the controller's, and of the lists', still to be drawn.
            popouts.setListContext(round % 2 == 0 ? .inbox : .today)
            if round % 3 == 0, let task = try stage.context.fetch(FetchDescriptor<TaskItem>()).first { task.title = "Task 00 \(round)" }
            if round % 2 == 0 { withAnimation(.easeOut(duration: 0.2)) { popouts.openQuickAdd(.today) } } else { popouts.openQuickAdd(.today) }
            if !isDark() { wrong.append("\(round): not dark as it opens") }
            stage.wait(round % 5 == 0 ? 0.3 : 0.02)
            if !isDark() { wrong.append("\(round): not dark") }
            popouts.setListContext(round % 2 == 0 ? .today : .inbox)
            if round % 4 == 0 { popouts.didSave() }
            switch round % 4 {
            case 0: withAnimation(.easeIn(duration: 0.2)) { popouts.beginClosingQuickAdd() }; stage.wait(0.02); popouts.closeQuickAdd()
            case 1: popouts.closeQuickAdd()
            case 2: withAnimation(.easeIn(duration: 0.2)) { popouts.closeAll() }
            default: popouts.beginClosingQuickAdd(); popouts.closeQuickAdd()
            }
            stage.wait(0.05)
            if isDark() { wrong.append("\(round): still dark") }
        }
        XCTAssertEqual(wrong, [])
    }

    /// The fireworks' window is there for as long as they last, lets every touch through, and nothing of it stays.
    func testTheFireworksComeAndGo() throws {
        let stage = try PhoneListStage(tasks: 3)
        self.stage = stage
        let scene = try XCTUnwrap(stage.window.windowScene)
        // (The keyboard has windows above the app's as well.)
        func overlay() -> UIWindow? { scene.windows.first { String(describing: type(of: $0)).contains("PassThrough") && !$0.isHidden } }
        for _ in 0..<5 { DelightStage.shared.play(CompletionCelebration(burst: .goldFireworks, visitor: false), at: CGPoint(x: 120, y: 300)) }
        let above = try XCTUnwrap(overlay(), "a window for them"), layer = try XCTUnwrap(above.rootViewController?.view.layer)
        func bursts() -> [CALayer] { (layer.sublayers ?? []).filter { ($0.sublayers ?? []).contains { $0.animation(forKey: "way") != nil } } }
        XCTAssertEqual(bursts().count, DelightStageModel.maxBursts)
        XCTAssertNil(above.hitTest(CGPoint(x: 120, y: 300), with: nil))
        XCTAssertTrue(stage.window.isKeyWindow)
        stage.wait(0.35)
        let image = UIGraphicsImageRenderer(bounds: above.bounds).image { _ in above.drawHierarchy(in: above.bounds, afterScreenUpdates: false) }
        let seen = try painted(image, round: CGPoint(x: 120, y: 300))
        XCTAssertGreaterThan(seen.near, 20, "they are seen round the place")
        XCTAssertLessThan(seen.far, seen.near / 4, "and nowhere else")
        for _ in 0..<60 where overlay() != nil { stage.wait(0.1) }
        XCTAssertNil(overlay())
        XCTAssertTrue(bursts().isEmpty)
    }

    /// How many pixels are covered within 130 points of a place, and farther away.
    private func painted(_ image: UIImage, round place: CGPoint) throws -> (near: Int, far: Int) {
        let source = try XCTUnwrap(image.cgImage), scale = image.scale, width = source.width, height = source.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        var near = 0, far = 0
        for at in stride(from: 3, to: pixels.count, by: 4) where pixels[at] > 60 {
            let x = CGFloat(at / 4 % width) / scale, y = CGFloat(at / 4 / width) / scale
            if hypot(x - place.x, y - place.y) < 130 { near += 1 } else { far += 1 }
        }
        return (near, far)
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
            let pill = try thePill(on: stage)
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
        // The keyboard's going may hold a busy simulator for a second.
        for _ in 0..<100 where popouts.state.isQuickAddOpen { turn(0.05) }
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
