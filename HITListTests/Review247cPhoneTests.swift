#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import UIKit
import HITListCore
@testable import HITList

/// Brief 247c on the iPhone: a reminder's banner tapped in the middle of a sentence in another task's card, which is a sheet there.
@MainActor
final class Review247cPhoneTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var popouts: PopoutController!
    private var window: UIWindow!
    private var suite = ""
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        suite = "review-247c-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
    }

    override func tearDown() async throws {
        popouts.closeAll()
        window?.rootViewController?.dismiss(animated: false)
        window?.isHidden = true
        window?.rootViewController = nil
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// The title in the sheet that is up, once there is one that says `words`.
    private func title(saying words: String) -> HighlightUITextView? {
        func fields(_ view: UIView) -> [HighlightUITextView] { (view as? HighlightUITextView).map { [$0] } ?? view.subviews.flatMap(fields) }
        for _ in 0..<60 {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            if top !== window.rootViewController, let field = top.flatMap({ fields($0.view).first { $0.text == words } }) { return field }
            wait(0.1)
        }
        return nil
    }

    func testATaskOpenedFromABannerWaitsForTheWordsInAnotherSheet() throws {
        let trip = TaskItem(title: "Trip"), other = TaskItem(title: "Haircut"), router = IntentRouter()
        for task in [trip, other] { container.mainContext.insert(task) }
        try container.mainContext.save()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.black.intentRouting(tab: .constant(.today), router: router)
            .popoutHost(popouts, style: .phone).environment(popouts).modelContainer(container))
        window.makeKeyAndVisible()
        wait(0.5)
        popouts.open(trip)
        let field = try XCTUnwrap(title(saying: "Trip"), "its sheet")
        field.selectedRange = NSRange(location: 4, length: 0)
        field.insertText(" to the lake")
        wait(0.3)
        router.open(task: other.id)
        wait(1)
        XCTAssertEqual(popouts.task?.id, trip.id)
        XCTAssertNotNil(title(saying: "Trip to the lake"), "the words are there")
        popouts.closeTask()
        XCTAssertNotNil(title(saying: "Haircut"), "the sheet of the task that was asked for, once the other has gone")
        XCTAssertEqual(popouts.task?.id, other.id)
    }
}
#endif
