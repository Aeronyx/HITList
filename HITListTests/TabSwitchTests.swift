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
        let at = CACurrentMediaTime()
        /// The titles of the pages there, and how much of each is seen.
        let bars: [String: CGFloat]
        /// The uppermost page's list: its place on the screen, and how much of its top the bars cover.
        let list: CGRect?
        let inset: CGFloat?
        let uppermost: String?

        /// The page is there in full, and no other.
        func isOnly(_ title: String) -> Bool { bars == [title: 1] }
    }

    /// Filmed until the page that goes is gone, not for so long: a slow machine takes a second and more to build a page (GitHub's, round 45).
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
        XCTAssertTrue(wait { Self.frame(of: window).isOnly("Today") }, "Today is up")
        wait(0.5)

        for (screen, title, left) in [(MobileTab.inbox, "Inbox", "Today"), (.browse, "Browse", "Inbox"), (.today, "Today", "Browse")] {
            var frames: [Frame] = []
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in
                MainActor.assumeIsolated { frames.append(Self.frame(of: window)) }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            ProbeDriver.shared.send(.tab(screen))
            XCTAssertTrue(wait { frames.last?.isOnly(title) == true }, "\(left) is gone")
            wait(0.1) // and stays so
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)

            let both = frames.filter { $0.bars.count == 2 }
            let began = try XCTUnwrap(both.first?.at, "\(title) comes in over \(left)"), ended = try XCTUnwrap(both.last?.at)
            // However few frames a slow machine draws of it: from the first of both to the one after the last.
            let after = frames.first { $0.at > ended }?.at ?? ended
            XCTAssertGreaterThan(after - began, HITMotion.TabSwitch.reducedDuration * 0.75, "\(title) comes in little by little: \(both.map(\.bars))")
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

    /// The light of the bar's buttons, which both pages have in the same place, in the middle of the change: read from the screen's own
    /// pixels, since what is wrong with it can't be told from any view's opacity.
    func testWhatBothPagesHaveInCommonDoesNotDim() throws {
        let container = ModelContainerFactory.preview()
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return XCTFail("no scene") }
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.windowLevel = .statusBar + 1
        window.rootViewController = UIHostingController(rootView: MobileShell(place: .constant(ShellPlace(tab: .today)))
            .environment(PopoutController()).preferredColorScheme(.dark).modelContainer(container))
        window.isHidden = false
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        XCTAssertTrue(wait { Self.frame(of: window).isOnly("Today") }, "Today is up")
        wait(1)
        let bar = try XCTUnwrap(Self.all(window).compactMap { $0 as? UINavigationBar }.last), frame = bar.convert(bar.bounds, to: window)
        let buttons = CGRect(x: frame.midX + 30, y: frame.minY, width: frame.width / 2 - 40, height: 50)
        for tab in [MobileTab.inbox, .today] {
            let before = Self.light(of: buttons, in: window)
            var during: [CGFloat] = []
            ProbeDriver.shared.send(.tab(tab))
            XCTAssertTrue(wait {
                let frame = Self.frame(of: window)
                if frame.bars.count == 2 { during.append(Self.light(of: buttons, in: window)) }
                return frame.isOnly(tab.title)
            }, "\(tab.title) alone")
            wait(0.5)
            let after = Self.light(of: buttons, in: window)
            XCTAssertGreaterThan(before, 0.05, "there are buttons")
            XCTAssertFalse(during.isEmpty, "seen in the middle of the change")
            XCTAssertGreaterThan(during.min() ?? 0, min(before, after) * 0.97, "to \(tab): \(before), then \(during)") // 0.74 before
        }
    }
    /// The mean light of a part of the window, 0 to 1, as it is on the screen.
    private static func light(of part: CGRect, in window: UIWindow) -> CGFloat {
        let size = CGSize(width: 64, height: 16)
        let image = UIGraphicsImageRenderer(size: part.size).image { _ in
            window.drawHierarchy(in: CGRect(origin: CGPoint(x: -part.minX, y: -part.minY), size: window.bounds.size), afterScreenUpdates: false)
        }
        var bytes = [UInt8](repeating: 0, count: Int(size.width * size.height))
        guard let context = CGContext(data: &bytes, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width),
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let picture = image.cgImage else { return 0 }
        context.draw(picture, in: CGRect(origin: .zero, size: size))
        return CGFloat(bytes.reduce(0) { $0 + Int($1) }) / CGFloat(bytes.count) / 255
    }

    private func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    /// Until it is so, ten seconds at most.
    private func wait(until isSo: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(10)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            if isSo() { return true }
        }
        return false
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
