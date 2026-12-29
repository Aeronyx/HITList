#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// The whole iPhone app (`ContentView`) on Today in a window of a test, and what its list looks like from moment to moment: the Mac's
/// `MacListStage` for the iPhone (round 44, brief 228).
@MainActor
final class PhoneListStage {
    let container: ModelContainer
    let window: UIWindow
    private(set) var popouts: PopoutController!
    private static var kept: [ModelContainer] = []
    var context: ModelContext { container.mainContext }

    init(tasks count: Int, prepare: (ModelContext) throws -> Void = { _ in }) throws {
        container = ModelContainerFactory.preview()
        let context = container.mainContext
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        let today = Calendar.current.startOfDay(for: Date())
        for index in 0..<count { context.insert(TaskItem(title: String(format: "Task %02d", index), dueDate: today)) }
        try prepare(context)
        try context.save()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.overrideUserInterfaceStyle = .dark
        let known = Set(PopoutController.live.map(ObjectIdentifier.init))
        window.rootViewController = UIHostingController(rootView: ContentView().preferredColorScheme(.dark).tint(Theme.accent).modelContainer(container))
        window.makeKeyAndVisible()
        _ = Self.listensForAccessibility
        wait(1)
        // Its rows, and what VoiceOver knows of them, by which the tests find them.
        for _ in 0..<60 where views(UICollectionView.self).isEmpty || row("Task 00") == nil { wait(0.25) }
        popouts = try XCTUnwrap(PopoutController.live.first { !known.contains(ObjectIdentifier($0)) }, "the window's popouts")
    }

    /// SwiftUI tells what VoiceOver would find only where something listens: this says that a test does, as a screen test's runner says it.
    private static let listensForAccessibility: Void = {
        typealias SetEnabled = @convention(c) (Int32) -> Void
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let set = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(set, to: SetEnabled.self)(1)
    }()

    func close() {
        popouts?.closeAll()
        window.isHidden = true
        window.rootViewController = nil
        Self.kept.append(container)
    }

    func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func views<T: UIView>(_ type: T.Type, in view: UIView? = nil) -> [T] {
        let view = view ?? window
        return (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    var list: UICollectionView { views(UICollectionView.self).max { $0.bounds.height < $1.bounds.height }! }

    /// The first thing VoiceOver finds under `root` that `isIt`.
    func element(under root: NSObject, where isIt: (NSObject) -> Bool) -> NSObject? {
        func walk(_ object: NSObject, _ depth: Int) -> NSObject? {
            guard depth < 60 else { return nil }
            if isIt(object) { return object }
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

    /// The row of the task called `title`.
    func row(_ title: String) -> UICollectionViewCell? {
        list.visibleCells.first { element(under: $0) { $0.accessibilityLabel?.contains(title) == true } != nil }
    }

    /// Presses the check of a row, as VoiceOver does.
    func check(_ row: UICollectionViewCell?) throws {
        let row = try XCTUnwrap(row, "a row on screen")
        let box = try XCTUnwrap(element(under: row) { $0.accessibilityLabel == "Complete task" }, "its check")
        XCTAssertTrue(box.accessibilityActivate())
    }

    /// Where `view` is seen now, in points from the window's top.
    func seen(_ view: UIView?) -> (top: CGFloat, opacity: Double)? {
        guard let view, view.window != nil else { return nil }
        var layer: CALayer = view.layer, top = (layer.presentation() ?? layer).bounds.minY, opacity: Double = 1
        while layer !== window.layer, let above = layer.superlayer {
            let now = layer.presentation() ?? layer
            opacity *= Double(now.opacity)
            top = now.convert(CGPoint(x: 0, y: top), to: above.presentation() ?? above).y
            layer = above
        }
        return (top, opacity)
    }

    /// Does `act` and looks at `views` until `seconds` later, and where `isOver` is given until it says so and its movement has come to
    /// rest; the first moment is from before.
    func film(_ views: [String: UIView?], for seconds: TimeInterval = 0.8, until isOver: () -> Bool = { true }, each: (Int) -> Void = { _ in }, _ act: () throws -> Void) rethrows -> [ListMoment] {
        var film: [ListMoment] = []
        let list = list
        func look(_ time: TimeInterval) {
            var moment = ListMoment(time: time, offset: (list.layer.presentation() ?? list.layer).bounds.minY)
            for (name, view) in views { if let now = seen(view) { (moment.tops[name], moment.opacities[name]) = (now.top, now.opacity) } }
            film.append(moment)
        }
        look(0)
        let start = CACurrentMediaTime()
        try act()
        var end = start + seconds
        var waits = !isOver()
        while CACurrentMediaTime() < end || (waits && CACurrentMediaTime() < start + 15) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.008))
            if waits, isOver() { (waits, end) = (false, max(end, CACurrentMediaTime() + 0.8)) }
            look(CACurrentMediaTime() - start)
            each(film.count)
        }
        return film
    }

    /// The window as it is on the screen now.
    func picture() -> Data? {
        UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }.pngData()
    }
}
#endif
