import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// How tall quick add's card is in each of its forms (`QuickAddPopout.Metrics`), empty, with a title of two lines, with an error and with
/// its question, measured in a window as the app draws it (round 44; George: "the task box should probably be a bit smaller/not as
/// tall"), and a picture of all of them.
@MainActor
final class QuickAddHeightTests: XCTestCase {
    private enum Form: String, CaseIterable { case inline, panel, phone, board }
    private enum State: String, CaseIterable { case empty, twoLines = "a title of two lines", error = "an error", asks = "it asks" }

    /// The height each card was laid out at.
    private final class Heights { var of: [String: CGFloat] = [:] }

    private static var kept: [ModelContainer] = []
    private var suites: [String] = []

    override func tearDown() async throws {
        for key in ["debugCardError", "debugAskDiscard"] { UserDefaults.standard.removeObject(forKey: key) }
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    }

    /// A window's width for the card, its own padding in it.
    private func width(_ form: Form) -> CGFloat {
        switch form {
        case .inline: 640
        case .panel: 560
        case .phone: 361
        case .board: UpcomingBoard.cardWidth
        }
    }

    private func card(_ form: Form, _ state: State, _ heights: Heights) throws -> some View {
        let suite = "QuickAddHeightTests-\(form)-\(state)"
        suites.append(suite)
        let popouts = PopoutController(draftDefaults: try XCTUnwrap(UserDefaults(suiteName: suite)), center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.openQuickAdd(.inbox, placement: form == .inline ? .inline("list") : .floating)
        let words = switch state {
        case .empty: ""
        // About one and a half lines of the card.
        case .twoLines: String(repeating: "call the plumber ", count: Int((width(form) - 32) / 90))
        default: "Call the plumber"
        }
        QuickAddDraftStore.save(QuickAddDraft(context: .inbox, text: words), card: try XCTUnwrap(popouts.state.quickAdd?.id), to: popouts.draftDefaults)
        return SwiftUI.Group {
            switch form {
            // Its row in a list, less the 4 pt above and under the card.
            case .inline: InlineAddRow(context: .inbox, key: "list").padding(.vertical, -4)
            case .panel: QuickAddPopout(context: .inbox, onClose: {})
            case .phone: QuickAddPopout(context: .inbox, closesAfterSave: true, onClose: {})
            case .board: CompactQuickAddCard(context: .inbox, isConfirmingDiscard: state == .asks, onClose: {})
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: HITRadius.card, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.of["\(form) \(state)"] = $0 }
        .frame(width: width(form))
        .environment(popouts)
    }

    /// Lays the cards out one under another in a window and gives back how tall each came out.
    private func measure(_ cards: [(Form, State)], _ name: String) throws -> [String: CGFloat] {
        let heights = Heights(), container = ModelContainerFactory.preview()
        Self.kept.append(container)
        let views = try cards.map { AnyView(try card($0.0, $0.1, heights)) }
        let root = VStack(spacing: HITSpacing.m) { ForEach(views.indices, id: \.self) { views[$0] }; Spacer(minLength: 0) }
            .padding(HITSpacing.l).background(Theme.background).preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body)
            .modelContainer(container)
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: -6000, y: 0, width: 700, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        window.contentView = host
        window.orderFront(nil)
        EventLoop.wait(1)
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = rep.representation(using: .png, properties: [:])
        window.contentView = nil
        window.close()
        #else
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 700, height: 900)
        window.rootViewController = UIHostingController(rootView: root.ignoresSafeArea())
        window.isHidden = false
        let end = Date().addingTimeInterval(1.5)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let png = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }.pngData()
        window.isHidden = true
        window.rootViewController = nil
        #endif
        if let png {
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return heights.of
    }

    private func height(_ all: [String: CGFloat], _ form: Form, _ state: State) throws -> CGFloat { try XCTUnwrap(all["\(form) \(state)"], "\(form) \(state)") }

    func testEveryFormIsAsTallAsItsMeasures() throws {
        #if os(macOS)
        let empty: [(Form, CGFloat)] = [(.inline, 87), (.panel, 97), (.board, 127)]
        #else
        // The iPad's panel has the iPhone's 48 pt pill in its line.
        let empty: [(Form, CGFloat)] = [(.phone, 151), (.panel, 115)]
        #endif
        let plain = try measure(empty.flatMap { [($0.0, .empty), ($0.0, .twoLines)] }, "228 the cards, empty and with two lines")
        UserDefaults.standard.set("No task was added.", forKey: "debugCardError")
        let wrong = try measure(empty.map { ($0.0, .error) }, "228 the cards with an error")
        UserDefaults.standard.removeObject(forKey: "debugCardError")
        for (form, expected) in empty {
            let one = try height(plain, form, .empty)
            XCTAssertEqual(one, expected, accuracy: 1, "\(form)")
            // A second line is a line of the title and nothing else.
            let line = try height(plain, form, .twoLines) - one
            XCTAssertEqual(line, Self.titleLine, accuracy: 2, "\(form), a title of two lines")
            let metrics: QuickAddPopout.Metrics = switch form { case .inline: .inline; case .panel: .panel; case .phone: .phone; case .board: .compact }
            XCTAssertEqual(try height(wrong, form, .error) - one, metrics.gap + Self.captionLine, accuracy: 2, "\(form), an error")
        }
    }

    #if os(macOS)
    /// "Discard this task?" is a row of the card's own under a hairline: beside its buttons in a list, over them in the board's column.
    func testTheQuestionAddsARowOfItsOwn() throws {
        UserDefaults.standard.set(true, forKey: "debugAskDiscard")
        let asks = try measure([(.inline, .asks), (.board, .asks)], "228 the cards as they ask")
        let button = HITButtonStyle.Size.small.height
        XCTAssertEqual(try height(asks, .inline, .asks), 87 + 1 + HITSpacing.m + button + QuickAddPopout.Metrics.inline.bottom, accuracy: 1)
        XCTAssertGreaterThan(try height(asks, .board, .asks), 127 + 1 + HITSpacing.m + button + HITSpacing.s + CompactQuickAddCard.padding, "the question over its buttons")
    }
    #endif

    /// Inter's lines at the title's and the error's size.
    #if os(macOS)
    private static let titleLine: CGFloat = 19, captionLine: CGFloat = 13
    #else
    private static let titleLine: CGFloat = 23, captionLine: CGFloat = 15
    #endif
}
