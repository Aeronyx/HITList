#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import UIKit
@testable import HITList

/// Round 45: the Flipboard has a round button of its own, across from the "+", since Browse took its place in the bar.
@MainActor
final class FlipboardButtonTests: XCTestCase {
    /// George's words for where: "bottom left". As tall as the "+", on its line, its left edge the island's.
    func testItsPlaceIsTheIslandsOwnEdgeAndThePlussLine() {
        XCTAssertEqual(IslandMetrics.flipboardButtonSize, FloatingAddButton.size.height, "as tall as the +, so on its line")
        XCTAssertEqual(IslandMetrics.flipboardButtonInset, IslandMetrics.sideInset, "its left edge is the island's")
        XCTAssertGreaterThanOrEqual(IslandMetrics.flipboardButtonSize, 44, "thumb-sized")
    }

    // MARK: Which button is lit

    /// The pills of the shell's island and of the round button.
    private struct Pills { let bar: IslandPillView, flipboard: IslandPillView }

    private func pills(in window: UIWindow) throws -> Pills {
        let all = Self.all(window).compactMap { $0 as? IslandPillView }.sorted { $0.bounds.width > $1.bounds.width }
        XCTAssertEqual(all.count, 2)
        return Pills(bar: try XCTUnwrap(all.first), flipboard: try XCTUnwrap(all.last))
    }

    /// While the Flipboard is on show its button is lit and none of the bar's, from whichever page one comes and however; and any of
    /// the bar's four takes the light back.
    func testTheFlipboardLightsItsButtonAndNoneOfTheBars() throws {
        let window = try shell(startingAt: .today)
        defer { close(window) }
        let pills = try self.pills(in: window)
        XCTAssertTrue(pills.bar.isLit)
        XCTAssertFalse(pills.flipboard.isLit)
        for tab in [MobileTab.flipboard, .browse, .flipboard, .inbox] {
            ProbeDriver.shared.send(.tab(tab))
            XCTAssertTrue(wait { self.titles(in: window) == [tab.title] }, "\(tab.title) alone")
            XCTAssertEqual(pills.flipboard.isLit, tab == .flipboard, tab.title)
            XCTAssertEqual(pills.bar.isLit, tab != .flipboard, tab.title)
            if let cell = MobileTab.bar.firstIndex(of: tab) { XCTAssertEqual(pills.bar.place.index, cell) }
            let light: CGFloat = tab == .flipboard ? 1 : 0
            XCTAssertEqual(pills.flipboard.pill.alpha, light, tab.title)
            XCTAssertEqual(pills.bar.pill.alpha, 1 - light, tab.title)
        }
        // A link, a widget and Siri ask through the router, and one shell takes it: this one, or that of the app the test runs in.
        IntentRouter.shared.open(.flipboard)
        let shells = [window] + (window.windowScene?.windows ?? []).filter { $0 !== window }
        XCTAssertTrue(wait { shells.contains { self.titles(in: $0) == ["Flipboard"] } })
        let taken = try XCTUnwrap(shells.first { titles(in: $0) == ["Flipboard"] })
        XCTAssertTrue(wait { (try? self.pills(in: taken)).map { $0.flipboard.isLit && !$0.bar.isLit } ?? false }, "lit whoever opened it")
    }

    /// Settings → General → Start screen: Flipboard.
    func testTheFlipboardAsStartScreenIsLitFromTheStart() throws {
        let window = try shell(startingAt: .flipboard)
        defer { close(window) }
        XCTAssertEqual(titles(in: window), ["Flipboard"])
        let pills = try self.pills(in: window)
        XCTAssertTrue(pills.flipboard.isLit && !pills.bar.isLit)
        XCTAssertEqual(pills.flipboard.pill.alpha, 1)
        XCTAssertEqual(pills.flipboard.pill.frame.size, CGSize(width: 38, height: 38), "round, 6 pt inside the button")
    }

    /// It goes and comes with the "+": a card open, both are away.
    func testItGoesAndComesWithThePlus() throws {
        let popouts = PopoutController()
        let window = try shell(startingAt: .today, popouts: popouts)
        defer { close(window) }
        func count() -> Int { Self.all(window).compactMap { $0 as? IslandPillView }.count }
        XCTAssertEqual(count(), 2)
        popouts.openQuickAdd(.inbox)
        XCTAssertTrue(wait { count() == 1 }, "the bar's alone, under the card")
        popouts.closeAll()
        XCTAssertTrue(wait { count() == 2 })
    }

    // MARK: The toasts

    /// Between the two buttons there is no room for what a toast says, on an iPhone 16 or an SE: so it stands above them, with the room
    /// it has always had.
    func testAToastsWordsDoNotFitBetweenTheTwoButtons() {
        func width(_ message: String, _ action: String = "Undo") -> CGFloat {
            UIHostingController(rootView: CompletionToast(message: message, action: action, onUndo: {}).fixedSize()
                .environment(\.dynamicTypeSize, .large)).sizeThatFits(in: CGSize(width: 2000, height: 200)).width
        }
        for (phone, screen) in [("iPhone 16", CGFloat(393)), ("iPhone SE", 375)] {
            let between = screen - IslandMetrics.flipboardButtonInset - IslandMetrics.flipboardButtonSize - HITSpacing.m - PopoutHost.toastTrailingClearance
            for message in ["Completed ‘Gym’", "Moved to Today", "Moved to Tomorrow", "Flipped ‘Shave’"] {
                XCTAssertGreaterThan(width(message), between, "\(message) on an \(phone)")
            }
            XCTAssertGreaterThan(width("Added to Inbox", "Open"), between, phone)
        }
        let insets = PopoutHost.phoneToastInsets
        XCTAssertGreaterThanOrEqual(insets.bottom, IslandMetrics.addButtonBottom + IslandMetrics.flipboardButtonSize + HITSpacing.s, "above both buttons")
        XCTAssertEqual(393 - insets.leading - insets.trailing, 273, "as wide as it was beside the + alone")
    }

    // MARK: Helpers

    private func shell(startingAt tab: MobileTab, popouts: PopoutController? = nil) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: MobileShell(place: .constant(ShellPlace(tab: tab)))
            .environment(popouts ?? PopoutController(draftDefaults: Self.noDrafts())).modelContainer(ModelContainerFactory.preview()))
        window.isHidden = false
        window.layoutIfNeeded()
        XCTAssertTrue(wait { self.titles(in: window) == [tab.title] }, "\(tab.title) is up")
        return window
    }

    /// A half-typed task another test left behind would hold what is asked for from outside (`PopoutController.holdsTyping`).
    private static func noDrafts() -> UserDefaults {
        let defaults = UserDefaults(suiteName: "FlipboardButtonTests")!
        defaults.removePersistentDomain(forName: "FlipboardButtonTests")
        return defaults
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func titles(in window: UIWindow) -> [String] {
        Self.all(window).compactMap { ($0 as? UINavigationBar)?.topItem?.title }
    }

    private static func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }

    /// Until it is so, ten seconds at most.
    private func wait(until isSo: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(10)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            if isSo() { return true }
        }
        return false
    }
}
#endif
