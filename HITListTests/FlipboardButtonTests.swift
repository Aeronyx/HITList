#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import UIKit
@testable import HITList

/// Round 46: the Flipboard has a button at the top left of a page and stands behind Today's in the bar.
@MainActor
final class FlipboardButtonTests: XCTestCase {
    // MARK: Which pages have the button

    /// Inbox, Today and Upcoming lead there, the Flipboard leads back, and Browse has the person's name in that corner.
    func testWhichPagesHaveTheButton() {
        XCTAssertEqual(MobileTab.allCases.map { FlipboardWay(on: $0) }, [.there, .there, .there, nil, .back])
    }

    /// As wide as the pill's controls, whether it is lit or not, and the pill under it round the glyph's middle.
    func testItsGlyphIsThePillsSize() {
        for bold in [false, true] {
            for scale in [CGFloat(2), 3] {
                let looks = [false, true].map { PillGlyph.Look(role: .page(isLit: $0), bold: bold, scale: scale, accent: .white) }
                for look in looks {
                    let image = PillGlyph.image(MobileTab.flipboard.symbol, look: look), insets = image.alignmentRectInsets
                    XCTAssertEqual(image.size.width - insets.left - insets.right, PillGlyph.alignmentWidth, accuracy: 0.01, "\(look)")
                }
                let plain = PillGlyph.image(MobileTab.flipboard.symbol, look: looks[0]), lit = PillGlyph.image(MobileTab.flipboard.symbol, look: looks[1])
                func height(_ image: UIImage) -> CGFloat { image.size.height - image.alignmentRectInsets.top - image.alignmentRectInsets.bottom }
                XCTAssertEqual(height(plain), height(lit), accuracy: 1, "and as tall, but for the heavier strokes")
                XCTAssertGreaterThanOrEqual(lit.size.width, PillGlyph.litDiameter)
                let middle = CGPoint(x: lit.alignmentRectInsets.left + PillGlyph.alignmentWidth / 2, y: lit.alignmentRectInsets.top + height(lit) / 2)
                XCTAssertGreaterThanOrEqual(min(middle.x, middle.y, lit.size.width - middle.x, lit.size.height - middle.y), PillGlyph.litDiameter / 2 - 0.01,
                                            "the pill is whole")
            }
        }
    }

    // MARK: The card

    /// On its edge a little after a tenth of a second, flat after three, and where it is when it is turned back meanwhile.
    func testTheCardTurnsOver() throws {
        let still = CardTurn(at: 0), turn = still.turned(to: 1, at: 10)
        XCTAssertEqual(still.side(at: 99), 0)
        XCTAssertEqual(turn.side(at: 9), 0, "not before")
        let sides = stride(from: 0, through: CardTurn.duration + 0.1, by: 1.0 / 120).map { turn.side(at: 10 + $0) }
        XCTAssertEqual(sides.first, 0)
        XCTAssertEqual(sides.last, 1)
        XCTAssertLessThan(sides.max() ?? 2, 1.02, "a hair too far, no more")
        let edge = Double(sides.firstIndex { $0 >= 0.5 } ?? 999) / 120, flat = Double(sides.firstIndex { $0 >= 0.99 } ?? 999) / 120
        XCTAssertEqual(edge, 0.12, accuracy: 0.02)
        XCTAssertEqual(flat, 0.32, accuracy: 0.03)
        let jumps = zip(sides, sides.dropFirst()).map { $1 - $0 }
        XCTAssertLessThan(jumps.max() ?? 1, 0.06, "no jump, at its end either")
        // Turned back before it has arrived, from where it is.
        let back = turn.turned(to: 0, at: 10.1)
        XCTAssertEqual(back.side(at: 10.1), turn.side(at: 10.1), accuracy: 1e-9)
        XCTAssertEqual(back.side(at: 11), 0)
        // Each face until, or from, the moment the card stands on its edge: no letter is seen from behind.
        for (side, seen) in [(0.0, [1, 0]), (1, [0, 1])] {
            let animation = try XCTUnwrap(turn.visibility(of: side) as? CAKeyframeAnimation), times = try XCTUnwrap(animation.keyTimes)
            XCTAssertEqual(animation.values as? [Int], seen)
            XCTAssertEqual(turn.side(at: 10 + times[1].doubleValue * CardTurn.duration), 0.5, accuracy: 0.01)
        }
        let early = try XCTUnwrap(back.visibility(of: 0) as? CAKeyframeAnimation) // it never stood on its edge
        XCTAssertEqual(early.values as? [Int], [1, 1])
    }

    private func wait(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    /// A finger that stays asks once, whatever it does then; one that has left in time asks nothing. The press it was part of is no press,
    /// and the next one is.
    func testAHold() {
        let hold = TabHold()
        var asked = 0
        hold.begin { asked += 1 }
        wait(TabHold.duration * 0.5)
        hold.end()
        wait(TabHold.duration)
        XCTAssertEqual(asked, 0, "a plain press")
        XCTAssertFalse(hold.isHeld)

        hold.begin { asked += 1 }
        XCTAssertTrue(wait { hold.isHeld })
        XCTAssertEqual(asked, 1)
        wait(TabHold.duration * 1.5)
        XCTAssertEqual(asked, 1, "once, however long it stays")
        hold.end()
        XCTAssertTrue(hold.isHeld, "the button's action may come after this")
        XCTAssertTrue(wait { !hold.isHeld }, "but not for long: VoiceOver's press never says that it begins")

        hold.begin { asked += 1 }
        XCTAssertTrue(wait { hold.isHeld })
        hold.end()
        hold.begin(then: nil)
        XCTAssertFalse(hold.isHeld, "the next press is its own")
        wait(TabHold.duration * 1.5)
        XCTAssertEqual(asked, 2)
        XCTAssertFalse(hold.isHeld, "and nothing is behind it")
    }

    // MARK: The bar

    private struct Bar { let pill: IslandPillView, card: TabCardView }

    private func bar(in window: UIWindow) throws -> Bar {
        // What lies in glass may come a frame after the page.
        _ = wait { Self.all(window).contains { $0 is TabCardView } }
        let all = Self.all(window)
        return Bar(pill: try XCTUnwrap(all.lazy.compactMap { $0 as? IslandPillView }.first), card: try XCTUnwrap(all.lazy.compactMap { $0 as? TabCardView }.first))
    }

    /// While the Flipboard is on show Today's button shows its other side, lit, from whichever page one comes and however; and any of the
    /// bar's four takes the light back.
    func testTheFlipboardIsTheOtherSideOfToday() throws {
        let window = try shell(startingAt: .today)
        defer { close(window) }
        let bar = try bar(in: window), today = try XCTUnwrap(MobileTab.bar.firstIndex(of: .today))
        XCTAssertFalse(bar.card.showsBack)
        for tab in [MobileTab.flipboard, .today, .flipboard, .browse, .flipboard, .inbox] {
            ProbeDriver.shared.send(.tab(tab))
            XCTAssertTrue(wait { self.titles(in: window) == [tab.title] }, "\(tab.title) alone")
            XCTAssertEqual(bar.card.showsBack, tab == .flipboard, tab.title)
            XCTAssertEqual(bar.pill.place.index, tab == .flipboard ? today : MobileTab.bar.firstIndex(of: tab), tab.title)
            XCTAssertEqual(bar.pill.place.isOver, tab == .flipboard, tab.title)
            XCTAssertEqual(bar.pill.turn.to, tab == .flipboard ? 1 : 0, "\(tab.title): it knows which side is up, slid there or turned")
            XCTAssertTrue(bar.card.window === window, "\(tab.title): one card for good")
        }
        // A link, a widget and Siri ask through the router: what the app itself puts on show takes it if that is there first.
        IntentRouter.shared.open(.flipboard)
        XCTAssertTrue(wait { IntentRouter.shared.request == nil }, "somebody took it")
        func card(in window: UIWindow) -> TabCardView? { Self.all(window).lazy.compactMap { $0 as? TabCardView }.first }
        let taken = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .first { card(in: $0)?.showsBack == true }, "it turns whoever opens the Flipboard")
        ProbeDriver.shared.send(.tab(.today))
        XCTAssertTrue(wait { card(in: taken)?.showsBack == false })
    }

    /// VoiceOver has the other side as an action of Today's button, and finds it there by its name once it is up.
    func testWhatVoiceOverFinds() throws {
        let stage = try PhoneListStage(tasks: 1)
        defer { stage.close() }
        func today() throws -> NSObject {
            try XCTUnwrap(stage.element(under: stage.window) {
                ["Today", "Flipboard"].contains($0.accessibilityLabel) && $0.accessibilityTraits.contains(.button) && $0.accessibilityFrame.minY > stage.window.bounds.height * 0.8
            }, "the bar's second")
        }
        func turn() throws -> UIAccessibilityCustomAction? { try today().accessibilityCustomActions?.first { $0.name == "Open Flipboard" } }
        XCTAssertEqual(try today().accessibilityLabel, "Today")
        let action = try XCTUnwrap(try turn())
        if let handler = action.actionHandler { _ = handler(action) } else { _ = (action.target as? NSObject)?.perform(action.selector, with: action) }
        XCTAssertTrue(wait { self.titles(in: stage.window) == ["Flipboard"] })
        XCTAssertEqual(try today().accessibilityLabel, "Flipboard")
        XCTAssertTrue(try today().accessibilityTraits.contains(.selected))
        XCTAssertNil(try turn(), "it is over already")
        XCTAssertTrue(try today().accessibilityActivate())
        XCTAssertTrue(wait { self.titles(in: stage.window) == ["Today"] }, "and a press turns it back")
    }

    /// Settings → General → Start screen: Flipboard.
    func testTheFlipboardAsStartScreenIsThatSideFromTheStart() throws {
        let window = try shell(startingAt: .flipboard)
        defer { close(window) }
        let bar = try bar(in: window)
        XCTAssertTrue(bar.card.showsBack)
        XCTAssertEqual(bar.pill.place.index, MobileTab.bar.firstIndex(of: .today))
        XCTAssertEqual(bar.card.subviews.map(\.alpha), [0, 1], "the one side, and nothing of the other")
        XCTAssertEqual(bar.card.subviews.compactMap { $0.layer.animationKeys() }.count, 0, "nothing turns")
    }

    /// Turning it takes nothing of the app's time: the last word is said before the page is built, and Core Animation has the rest.
    func testTheCardTurnsByItself() throws {
        let window = try shell(startingAt: .today)
        defer { close(window) }
        let card = try bar(in: window).card
        let front = TabFace(tab: .today, isLit: true), back = TabFace(tab: .flipboard, isLit: true)
        card.show(front, back, showsBack: true, isCalm: false)
        XCTAssertEqual(card.subviews.map(\.alpha), [0, 1])
        for face in card.subviews {
            XCTAssertEqual(Set(face.layer.animationKeys() ?? []), ["turn", "seen"])
            for key in ["turn", "seen"] {
                let animation = face.layer.animation(forKey: key)
                XCTAssertEqual(animation?.duration ?? 0, CardTurn.duration, accuracy: 0.001)
                XCTAssertEqual(animation?.isRemovedOnCompletion, true, "then it lies still")
            }
            face.layer.removeAllAnimations()
        }
        // Reduce Motion, or Reduce effects: nothing turns.
        card.show(front, back, showsBack: false, isCalm: true)
        for face in card.subviews { XCTAssertNil(face.layer.animation(forKey: "turn")) }
        XCTAssertEqual(card.subviews.map(\.alpha), [1, 0])
    }

    // MARK: There and back

    /// Back where one was, with the list that was open there.
    func testTheFlipboardLeadsBackToThePageItWasOpenedFrom() throws {
        let container = ModelContainerFactory.preview(), group = Project(name: "Garden")
        container.mainContext.insert(group)
        try container.mainContext.save()
        for (tab, routes, title) in [(MobileTab.inbox, [SidebarItem](), "Inbox"), (.browse, [.project(group.id)], "Garden"), (.upcoming, [], "Upcoming")] {
            let held = Held(ShellPlace(tab: tab, routes: routes))
            let window = try shell(held, title: title, container: container)
            defer { close(window) }
            ProbeDriver.shared.send(.tab(.flipboard))
            XCTAssertTrue(wait { self.titles(in: window) == ["Flipboard"] })
            XCTAssertEqual(held.place.tab, .flipboard)
            try pressTheCorner(in: window)
            XCTAssertTrue(wait { self.titles(in: window) == [title] }, "back to \(title): \(titles(in: window))")
            XCTAssertEqual(held.place.tab, tab)
            XCTAssertEqual(held.place.routes, routes)
            // And there again: the same button, where there is one.
            guard routes.isEmpty else { continue }
            try pressTheCorner(in: window)
            XCTAssertTrue(wait { self.titles(in: window) == ["Flipboard"] }, title)
        }
    }

    // MARK: The toasts

    /// Beside the "+" there is the room for what a toast says that there was in 1.0.3, on an iPhone 16 and an SE.
    func testAToastsWordsFitBesideThePlus() {
        func width(_ message: String, _ action: String = "Undo") -> CGFloat {
            UIHostingController(rootView: CompletionToast(message: message, action: action, onUndo: {}).fixedSize()
                .environment(\.dynamicTypeSize, .large)).sizeThatFits(in: CGSize(width: 2000, height: 200)).width
        }
        let insets = PopoutHost.phoneToastInsets
        for message in ["Completed ‘Gym’", "Moved to Today", "Moved to Tomorrow", "Flipped ‘Shave’"] {
            XCTAssertLessThanOrEqual(width(message), 393 - insets.leading - insets.trailing, message)
        }
        XCTAssertLessThanOrEqual(width("Added to Inbox", "Open"), 375 - insets.leading - insets.trailing)
        XCTAssertEqual(393 - insets.leading - insets.trailing, 273)
    }

    // MARK: Helpers

    /// What `ContentView` keeps of the shell.
    private final class Held {
        var place: ShellPlace
        init(_ place: ShellPlace) { self.place = place }
    }

    private func shell(startingAt tab: MobileTab) throws -> UIWindow { try shell(Held(ShellPlace(tab: tab)), title: tab.title) }

    private func shell(_ held: Held, title: String, container: ModelContainer = ModelContainerFactory.preview()) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: MobileShell(place: Binding(get: { held.place }, set: { held.place = $0 }))
            .environment(PopoutController(draftDefaults: Self.noDrafts())).modelContainer(container))
        window.isHidden = false
        window.layoutIfNeeded()
        XCTAssertTrue(wait { self.titles(in: window) == [title] }, "\(title) is up")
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

    /// The one button of the system's bar at the top left.
    private func pressTheCorner(in window: UIWindow) throws {
        let bar = try XCTUnwrap(Self.all(window).lazy.compactMap { $0 as? UINavigationBar }.last)
        let items = (bar.topItem?.leadingItemGroups ?? []).flatMap(\.barButtonItems)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        if let action = item.primaryAction {
            action.performWithSender(item, target: nil)
        } else if let selector = item.action, let target = item.target as? NSObject {
            _ = target.perform(selector, with: item)
        } else {
            XCTFail("a button that does nothing by itself: \(item), \(item.customView.map { "\($0)" } ?? "no view")")
        }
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
