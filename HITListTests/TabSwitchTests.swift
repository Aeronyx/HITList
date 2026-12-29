#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import UIKit
@testable import HITList

/// Round 44, brief 233 (George: "the screen transition is a bit jumpy/flickery"): the iPhone's change of tab, frame by frame, in the
/// shell itself. The page that comes is where it will be from its first frame on, over the one that goes, which stays as it was.
@MainActor
final class TabSwitchTests: XCTestCase {
    private struct Frame {
        let bars: [String: CGFloat]
        /// The uppermost page's list: its place on the screen, and how much of its top the bars cover.
        let list: CGRect?
        let inset: CGFloat?
        let uppermost: String?
    }

    func testTheComingPageIsInPlaceAtOnceAndTheOneThatGoesStaysOpaque() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        let today = Calendar.current.startOfDay(for: Date())
        for n in 0..<40 { context.insert(TaskItem(title: "Task \(n)", dueDate: today)) }
        try context.save()
        let places = PagePlaces.shared
        PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "TabSwitchTests")!, forgets: true)
        defer { PagePlaces.shared = places }

        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return XCTFail("no scene") }
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.rootViewController = UIHostingController(rootView: MobileShell(place: .constant(ShellPlace(tab: .today)))
            .environment(PopoutController()).modelContainer(container))
        window.isHidden = false
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        wait(1)

        for (screen, title, left) in [(MobileTab.inbox, "Inbox", "Today"), (.today, "Today", "Inbox")] {
            var frames: [Frame] = []
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in
                MainActor.assumeIsolated { frames.append(Self.frame(of: window)) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            ProbeDriver.shared.send(.tab(screen))
            wait(0.6)
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)

            let both = frames.filter { $0.bars.count == 2 }
            XCTAssertGreaterThan(both.count, 2, "\(title) comes in over several frames")
            for frame in both {
                XCTAssertGreaterThan(frame.bars[left] ?? 0, 0.99, "\(left) stays under \(title): \(both.map(\.bars))")
                XCTAssertEqual(frame.uppermost, title, "and \(title) is over it")
            }
            XCTAssertLessThan(both.first?.bars[title] ?? 1, 0.9, "\(title) fades in")
            let coming = frames.filter { $0.uppermost == title }
            for frame in coming {
                XCTAssertEqual(frame.list, coming.last?.list, "its list is in place from the first frame: \(coming.map { $0.list?.minY ?? -1 })")
                XCTAssertEqual(frame.inset, coming.last?.inset, "and so is its title: \(coming.map { $0.inset ?? -1 })")
            }
            XCTAssertEqual(frames.last?.bars, [title: 1], "\(left) is gone")
        }
    }

    private func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private static func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }

    /// How much of a view is seen, its ancestors' opacity too.
    private static func opacity(of view: UIView) -> CGFloat {
        sequence(first: view.layer, next: \.superlayer).reduce(1) { $0 * CGFloat($1.opacity) }
    }

    private static func frame(of window: UIWindow) -> Frame {
        let views = all(window), bars = views.compactMap { $0 as? UINavigationBar }
        let list = views.compactMap { $0 as? UICollectionView }.last
        return Frame(bars: Dictionary(bars.map { ($0.topItem?.title ?? "", opacity(of: $0)) }) { $1 },
                     list: list.map { $0.convert($0.bounds, to: window) }, inset: list?.adjustedContentInset.top,
                     uppermost: bars.last?.topItem?.title)
    }
}
#endif
