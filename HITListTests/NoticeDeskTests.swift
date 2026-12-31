import SwiftUI
import XCTest
@testable import HITList

/// Round 45: the one card that slides in by itself. Never in the first seconds, never over what a person is in the middle of, one at
/// a time, and none that has settled meanwhile. The desk sees an app of the test's own, whose second is as short as it likes.
@MainActor
final class NoticeDeskTests: XCTestCase {
    private var isInFront = true
    private var isClear = true
    private var now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    /// What has been done, in order.
    private var done: [String] = []
    /// Each look the desk is to take, and what happens before it.
    private var looks: [() -> Void] = []
    private var desk: NoticeDesk!

    override func setUp() async throws {
        desk = NoticeDesk(.init(isInFront: { [unowned self] in isInFront }, isClear: { [unowned self] in isClear },
                                now: { [unowned self] in now }, aMoment: { [unowned self] in await nextLook() }))
    }

    /// The desk's second: the next thing the test has lined up, or, with nothing more, a wait it never comes back from while the
    /// test looks at what there is.
    private var ran: CheckedContinuation<Void, Never>?
    private var held: [CheckedContinuation<Void, Never>] = []
    private func nextLook() async {
        guard !looks.isEmpty else {
            ran?.resume()
            ran = nil
            await withCheckedContinuation { held.append($0) }
            return
        }
        now += 1
        looks.removeFirst()()
    }

    override func tearDown() async throws {
        isInFront = false // the look that is let go ends
        for one in held { one.resume() }
        held = []
        await Task.yield()
        desk = nil
    }

    /// Lets the desk look `count` times, a second apart, with `change` before one of them.
    private func look(_ count: Int, before index: Int = 0, _ change: @escaping () -> Void = {}) async {
        looks = (0..<count).map { $0 == index ? change : {} }
        if let one = held.popLast() { one.resume() }
        await withCheckedContinuation { (wait: CheckedContinuation<Void, Never>) in
            ran = wait
            // A desk that has stopped looking never comes to the end of the list.
            Task {
                for _ in 0..<200 where ran != nil { await Task.yield() }
                ran?.resume()
                ran = nil
            }
        }
    }

    private func notice(_ topic: Notice.Topic, _ title: String = "Hello", holds: @escaping @MainActor () -> Bool = { true }) -> Notice {
        Notice(topic: topic, symbol: "app.badge", title: title, action: "Do it", holds: holds,
               shown: { self.done.append("shown \(title)") }, act: { self.done.append("act \(title)") },
               putOff: { self.done.append("later \(title)") })
    }

    func testItWaitsForFourQuietSeconds() async {
        desk.offer(notice(.badge))
        XCTAssertNil(desk.card)
        await look(3)
        XCTAssertNil(desk.card, "three seconds")
        await look(2)
        XCTAssertEqual(desk.card?.title, "Hello")
        XCTAssertEqual(done, ["shown Hello"])
        desk.act()
        XCTAssertNil(desk.card)
        XCTAssertEqual(done, ["shown Hello", "act Hello"])
        desk.act()
        desk.putOff()
        XCTAssertEqual(done.count, 2, "once")
    }

    func testWhateverCoversTheListsStartsTheWaitAgain() async {
        desk.offer(notice(.badge))
        await look(3)
        await look(1) { self.isClear = false }
        XCTAssertNil(desk.card, "a card was opened in the last second")
        await look(20)
        XCTAssertNil(desk.card, "as long as it is open")
        await look(4) { self.isClear = true }
        XCTAssertNil(desk.card, "closed: three seconds since")
        await look(1)
        XCTAssertNotNil(desk.card)
    }

    func testItStopsLookingBehindAnotherAppAndWithNothingToSay() async {
        desk.offer(notice(.badge))
        await look(2) { self.isInFront = false }
        XCTAssertTrue(held.isEmpty, "the look has ended")
        XCTAssertEqual(desk.waiting.count, 1, "and the notice still waits")
        isInFront = true
        desk.withdraw(.badge)
        XCTAssertTrue(desk.waiting.isEmpty)
        await look(10)
        XCTAssertNil(desk.card)
        XCTAssertEqual(done, [])
    }

    func testOneAtATimeTheUpdateFirstAndTheNextWhenTheyComeBack() async {
        desk.offer(notice(.badge, "Badge"))
        desk.offer(notice(.update, "Update"))
        await look(6)
        XCTAssertEqual(desk.card?.title, "Update")
        desk.putOff()
        XCTAssertEqual(done, ["shown Update", "later Update"])
        desk.offer(notice(.badge, "Badge"))
        await look(10)
        XCTAssertNil(desk.card, "not a second one while they are here")
        desk.cameBack()
        desk.offer(notice(.badge, "Badge"))
        await look(6)
        XCTAssertEqual(desk.card?.title, "Badge")
    }

    func testWhatHasSettledMeanwhileIsNotSaid() async {
        var holds = true
        desk.offer(notice(.badge, holds: { holds }))
        await look(5) { holds = false }
        XCTAssertNil(desk.card)
        XCTAssertEqual(done, [])
        // And one on show goes with its reason.
        holds = true
        desk.offer(notice(.badge, holds: { holds }))
        await look(6)
        XCTAssertNotNil(desk.card)
        desk.withdraw(.update)
        XCTAssertNotNil(desk.card)
        desk.withdraw(.badge)
        XCTAssertNil(desk.card)
    }

    func testNewsOnTheSameTopicTakesTheOldOnesPlace() async {
        desk.offer(notice(.update, "1.0.5"))
        desk.offer(notice(.update, "1.0.6"))
        XCTAssertEqual(desk.waiting.map(\.title), ["1.0.6"])
        await look(6)
        desk.offer(notice(.update, "1.0.7"))
        XCTAssertEqual(desk.card?.title, "1.0.7", "on the card itself, with no second one")
        XCTAssertEqual(done, ["shown 1.0.6"])
    }

    // MARK: Its place and its looks

    /// Clear of what stands in the same corner: the "+" and whoever sits on it on the iPhone, the navigation bar on the iPad.
    func testItsPlace() {
        let phone = NoticeHost.insets(.tabs, island: .bottom, companion: 30)
        XCTAssertEqual(phone.bottom, IslandMetrics.chromeHeight + 30 + HITSpacing.m)
        XCTAssertEqual(phone.leading, IslandMetrics.sideInset)
        XCTAssertLessThan(NoticeHost.insets(.tabs, island: .side(.trailing), companion: 0).bottom, IslandMetrics.chromeHeight,
                          "the Duo's outer display has its island at the side")
        #if os(iOS)
        XCTAssertGreaterThanOrEqual(NoticeHost.insets(.split, island: .bottom, companion: 0).top, 54)
        #endif
        XCTAssertGreaterThanOrEqual(NoticeCard.buttonHeight, 28)
    }

    func testPictures() throws {
        var cards = [Notice(topic: .update, symbol: "arrow.down.circle", title: "HITList 1.0.5 is out", action: "Update", act: {})]
        #if os(iOS)
        cards.append(Notice(topic: .badge, symbol: "app.badge", title: BadgeQuestion.title, detail: BadgeQuestion.detail,
                            action: BadgeQuestion.action, act: {}))
        let width: CGFloat = 393
        #else
        cards.append(Notice(topic: .update, symbol: "arrow.down.circle", title: "HITList 1.0.5 is out", detail: "HITList restarts to use it",
                            action: "Update", act: {}))
        let width: CGFloat = 393
        #endif
        for (size, name) in [(DynamicTypeSize.large, "ordinary"), (.accessibility3, "large text")] {
            let page = VStack(spacing: HITSpacing.xl) {
                ForEach(cards.indices, id: \.self) { NoticeCard(notice: cards[$0], act: {}, putOff: {}) }
            }
            .padding(HITSpacing.l)
            .frame(width: width)
            .background(Theme.background)
            .environment(\.colorScheme, .dark)
            .environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: page)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            #if os(macOS)
            let attachment = XCTAttachment(image: NSImage(cgImage: image, size: .zero))
            #else
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            #endif
            attachment.name = "Notice cards, \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

#if os(iOS)
/// The one thing the desk says about the badge: iOS wants a yes for it, once, with HITList's own words first.
@MainActor
final class BadgeQuestionTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "BadgeQuestionTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testWhenItIsDue() {
        typealias S = BadgeQuestion.Situation
        XCTAssertTrue(BadgeQuestion.isDue(S()))
        XCTAssertFalse(BadgeQuestion.isDue(S(isOn: false)), "switched off")
        XCTAssertFalse(BadgeQuestion.isDue(S(isUndecided: false)), "allowed or refused already")
        XCTAssertFalse(BadgeQuestion.isDue(S(asked: true)), "once")
        XCTAssertFalse(BadgeQuestion.isDue(S(count: 0)), "no number to show")
        XCTAssertFalse(BadgeQuestion.isDue(S(isLaterLaunch: false)), "never at the very first launch")
        let now = Date()
        XCTAssertFalse(BadgeQuestion.isDue(S(otherQuestionAt: now.addingTimeInterval(-3600), now: now)), "one question a day")
        XCTAssertTrue(BadgeQuestion.isDue(S(otherQuestionAt: now.addingTimeInterval(-2 * 86_400), now: now)))
    }

    func testTheCardAsksOnceAndNotNowLeavesTheSwitchAlone() async throws {
        let desk = NoticeDesk(.init(isInFront: { false }))
        var asked = 0
        func look(count: Int, later: Bool = true) {
            BadgeQuestion.look(count: count, defaults: defaults, desk: desk, isLaterLaunch: later) { asked += 1 }
        }
        look(count: 2, later: false)
        XCTAssertTrue(desk.waiting.isEmpty)
        look(count: 2)
        let notice = try XCTUnwrap(desk.waiting.first)
        XCTAssertEqual(notice.topic, .badge)
        XCTAssertTrue(notice.holds())
        look(count: 0)
        XCTAssertTrue(desk.waiting.isEmpty, "the last of today's was done before its moment came")
        XCTAssertFalse(defaults.bool(forKey: BadgeQuestion.askedKey), "it has not been shown yet")
        look(count: 1)
        notice.shown()
        XCTAssertTrue(defaults.bool(forKey: BadgeQuestion.askedKey))
        notice.putOff()
        XCTAssertNil(defaults.object(forKey: Preferences.showBadge), "Not now is no choice about the switch")
        XCTAssertEqual(asked, 0, "iOS is asked only by the button")
        look(count: 3)
        XCTAssertTrue(desk.waiting.isEmpty, "once")
        notice.act()
        for _ in 0..<100 where asked == 0 { await Task.yield() }
        XCTAssertEqual(asked, 1)
        defaults.set(false, forKey: Preferences.showBadge)
        XCTAssertFalse(notice.holds(), "switched off while it waited")
    }
}
#endif
