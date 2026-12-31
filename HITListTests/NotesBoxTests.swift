import XCTest
import SwiftUI
import SwiftData
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import HITListCore
@testable import HITList

/// The description's box and the buttons at its lower edge (round 45, brief 244; George: "The description editing/markup tools are great,
/// but oddly placed far below the text box that they relate to"): coming and going they move nothing by more than their own height, and
/// never the words; a press on them never ends the writing; and where the box goes on out of sight they stand at the edge of what one sees.
@MainActor
final class NotesBoxTests: XCTestCase {
    @MainActor
    @Observable
    final class Model {
        var text = "one\ntwo"
        var place = NotesLook.Place.card
        var width: CGFloat = 345
        /// The part of a scrolling page that is in sight; nil: no page.
        var page: CGFloat?
        var maxLines = 12
        var isGoing = false
        var isFocused = false
        let formatter = NotesFormatter()
        @ObservationIgnored var exits = 0
        @ObservationIgnored var tools: [Bool] = []
    }

    private struct Host: View {
        @Bindable var model: Model

        var body: some View {
            let column = VStack(spacing: 0) {
                NotesBox(text: $model.text, focus: $model.isFocused, formatter: model.formatter, place: model.place, maxLines: model.maxLines,
                         isGoing: model.isGoing, identifier: "notes", onTools: { model.tools.append($0) }, onExit: { model.exits += 1 }, onSubmit: {})
                Marker()
                Color.clear.frame(height: 40)
            }
            VStack(spacing: 0) {
                if let page = model.page {
                    ScrollView { column }.frame(height: page)
                } else {
                    column
                }
                Spacer(minLength: 0)
            }
            .frame(width: model.width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.surface)
            .ignoresSafeArea()
        }
    }

    // MARK: A window

    #if os(iOS)
    private typealias PlatformView = UIView
    private typealias TitleView = HighlightUITextView
    private final class MarkerView: UIView {}
    private struct Marker: UIViewRepresentable {
        func makeUIView(context: Context) -> MarkerView { MarkerView() }
        func updateUIView(_ view: MarkerView, context: Context) {}
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarkerView, context: Context) -> CGSize? { CGSize(width: 10, height: 4) }
    }
    private var window: UIWindow!

    private func open(_ view: some View) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view.preferredColorScheme(.dark))
        window.makeKeyAndVisible()
        spin(0.4)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.004)) }
    }

    private func all<V: UIView>(_ type: V.Type, in view: UIView? = nil) -> [V] {
        guard let view = view ?? window else { return [] }
        return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    /// From the window's top.
    private func frame(_ view: UIView) -> CGRect { view.convert(view.bounds, to: nil) }
    private func words() throws -> NotesUITextView { try XCTUnwrap(all(NotesUITextView.self).first) }
    private func write(_ view: UIView) { _ = view.becomeFirstResponder() }
    private func rest() { window.endEditing(true) }
    private func isWriting() throws -> Bool { try words().isFirstResponder }
    #else
    private typealias PlatformView = NSView
    private typealias TitleView = HighlightNSTextView
    private final class MarkerView: NSView {}
    private struct Marker: NSViewRepresentable {
        func makeNSView(context: Context) -> MarkerView { MarkerView() }
        func updateNSView(_ view: MarkerView, context: Context) {}
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarkerView, context: Context) -> CGSize? { CGSize(width: 10, height: 4) }
    }
    private var window: NSWindow!

    private func open(_ view: some View, size: NSSize = NSSize(width: 600, height: 480)) throws {
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: view.preferredColorScheme(.dark))
        window.makeKeyAndOrderFront(nil)
        spin(0.4)
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
    }

    private func spin(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    private func all<V: NSView>(_ type: V.Type, in view: NSView? = nil) -> [V] {
        guard let view = view ?? window?.contentView else { return [] }
        return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    /// From the window's top.
    private func frame(_ view: NSView) -> CGRect {
        let rect = view.convert(view.bounds, to: nil)
        return CGRect(x: rect.minX, y: window.contentView!.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }
    private func words() throws -> NotesScrollView { try XCTUnwrap(all(NotesScrollView.self).first) }
    private func text() throws -> NotesNSTextView { try XCTUnwrap(all(NotesNSTextView.self).first) }
    private func write(_ view: NSView) { window.makeFirstResponder((view as? NSScrollView)?.documentView ?? view) }
    private func rest() { window.makeFirstResponder(nil) }
    private func isWriting() throws -> Bool { window.firstResponder === (try text()) }

    /// At `point` from the window's top.
    private func click(_ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: point.x, y: window.contentView!.bounds.height - point.y), modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            spin(0.02)
        }
        spin(0.03)
    }
    #endif

    private func wait(until isThere: () throws -> Bool) rethrows {
        for _ in 0..<60 where try !isThere() { spin(0.05) }
    }

    /// Where the words and the marker under the box are seen, over and over until all is at rest.
    private func watch(_ act: () throws -> Void) throws -> (words: [CGRect], under: [CGFloat]) {
        let view = try words(), marker = try XCTUnwrap(all(MarkerView.self).first)
        var words = [frame(view)], under = [frame(marker).minY]
        try act()
        for _ in 0..<120 {
            spin(0.004)
            words.append(frame(view))
            under.append(frame(marker).minY)
        }
        return (words, under)
    }

    /// Until what is under the box has stood still for a while: on a busy Mac a simulator takes its time over the way there.
    private func settle() throws {
        let marker = try XCTUnwrap(all(MarkerView.self).first)
        var last = CGFloat.nan, same = 0
        for _ in 0..<600 where same < 40 {
            spin(0.01)
            let now = frame(marker).minY
            same = now == last ? same + 1 : 0
            last = now
        }
    }

    // MARK: What moves

    /// The words stand still, and what is under the box goes down by the buttons' height, no more, and comes back.
    func testTheWordsStandStillWhileTheButtonsComeAndGo() throws {
        for place in [NotesLook.Place.card, .box] {
            let model = Model()
            model.place = place
            try open(Host(model: model))
            for turn in 1...2 {
                let come = try watch { write(try words()) }
                XCTAssertTrue(try isWriting())
                XCTAssertEqual(Set(come.words.map(\.debugDescription)).count, 1, "\(place), turn \(turn): the words moved: \(come.words.first!) to \(come.words.last!)")
                XCTAssertEqual(come.under.last! - come.under.first!, NotesFormatBar.height, accuracy: 0.5, "\(place): what is under it")
                XCTAssertEqual(come.under, come.under.sorted(), "\(place): in one direction")
                XCTAssertGreaterThan(Set(come.under).count, 4, "\(place): step by step, along with the box")
                let go = try watch { rest() }
                XCTAssertFalse(try isWriting())
                XCTAssertEqual(Set(go.words.map(\.debugDescription)).count, 1, "\(place), turn \(turn): the words moved as they went")
                XCTAssertEqual(go.under.last!, come.under.first!, accuracy: 0.5, "\(place): back where it was")
                XCTAssertEqual(go.under, go.under.sorted(by: >), "\(place): in one direction")
                XCTAssertGreaterThan(Set(go.under).count, 4, "\(place): step by step")
            }
            XCTAssertEqual(model.tools, [true, false, true, false], "the card is told, once each time")
        }
    }

    /// Asked for (a card's Description pill, quick add's "+"), the buttons come with the box and not after the keyboard, whenever that gets there,
    /// which keeps it; and go again if it never does.
    func testTheButtonsComeWithTheBoxThatIsAskedFor() throws {
        for wait in [0, 0.01, 0.03, 0.06, 0.1, 0.15, 0.2, 0.3, 0.5] {
            let model = Model()
            try open(Host(model: model))
            model.formatter.expect()
            self.wait { model.tools == [true] }
            XCTAssertEqual(model.tools, [true])
            XCTAssertFalse(model.formatter.isWriting)
            spin(wait)
            write(try words())
            spin(1.2)
            XCTAssertTrue(try isWriting(), "the keyboard came \(wait) s after them and stays")
            XCTAssertEqual(model.tools, [true], "\(wait) s: one coming, though it was told of twice")
        }
        let model = Model()
        try open(Host(model: model))
        model.formatter.expect()
        wait { model.tools.count == 2 }
        XCTAssertEqual(model.tools, [true, false], "the keyboard never came")
    }

    /// A card on its way out goes as it is.
    func testABoxThatIsGoingStaysAsItIs() throws {
        let model = Model()
        try open(Host(model: model))
        write(try words())
        wait { model.tools == [true] }
        try settle()
        model.isGoing = true
        spin(0.05)
        let seen = try watch { rest() }
        XCTAssertEqual(Set(seen.under).count, 1, "nothing is laid out again while the card fades")
        XCTAssertEqual(model.tools, [true])
    }

    /// From the title to the description and back in the cards themselves: the keyboard stays where it was sent, though the box, the foot and
    /// the fields are all drawn again for it.
    func testInTheCardsTheKeyboardStaysWhereItWasSent() throws {
        let suite = "NotesBoxTests", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        let task = TaskItem(title: "Pack for the trip", notes: "one")
        container.mainContext.insert(task)
        popouts.openQuickAdd(.inbox)
        var draft = QuickAddDraft(context: .inbox, text: "Pack for the trip")
        draft.reveal(.description)
        QuickAddDraftStore.save(draft, card: try XCTUnwrap(popouts.state.quickAdd?.id), to: defaults)
        for (name, card) in [("quick add", AnyView(QuickAddPopout(context: .inbox, closesAfterSave: true, onClose: {}))), ("the editor", AnyView(TaskPopout(task: task)))] {
            try open(card.frame(width: 361).environment(popouts).modelContainer(container))
            let title = try XCTUnwrap(all(TitleView.self).first), notes = try words()
            func has(_ view: PlatformView) -> Bool {
                #if os(iOS)
                view.isFirstResponder
                #else
                window.firstResponder === ((view as? NSScrollView)?.documentView ?? view)
                #endif
            }
            for turn in 0..<10 {
                for (field, view) in [("the description", notes as PlatformView), ("the title", title)] {
                    write(view)
                    // Sometimes the next is sent while the last is still settling.
                    spin([0.4, 0.02, 0.1, 0.2, 0.05][turn % 5])
                    XCTAssertTrue(has(view), "\(name), turn \(turn): \(field)")
                }
            }
            spin(0.5)
            XCTAssertTrue(has(title), "\(name), at the end")
        }
    }

    /// Quick add on the iPhone stands on the keyboard and can only grow upward: the title, the description, the × and the pill keep their
    /// places all the same, at every frame, as the description's buttons come and go.
    #if os(iOS)
    func testInTheIPhonesQuickAddTheTitleAndTheWordsStandStill() throws {
        let suite = "NotesBoxTests", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.openQuickAdd(.inbox)
        var draft = QuickAddDraft(context: .inbox, text: "Pack for the trip tomorrow")
        draft.reveal(.description)
        draft.notes = "one\ntwo"
        QuickAddDraftStore.save(draft, card: try XCTUnwrap(popouts.state.quickAdd?.id), to: defaults)
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        try open(QuickAddPopout(context: .inbox, closesAfterSave: true, onClose: {}).background(Theme.surface).padding(.horizontal, 12)
            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 360).ignoresSafeArea().environment(popouts).modelContainer(container))
        let title = try XCTUnwrap(all(HighlightUITextView.self).first), notes = try words()
        write(title)
        spin(0.6)
        func film(_ act: () -> Void) -> (title: [CGRect], notes: [CGRect]) {
            var titles = [frame(title)], words = [frame(notes)]
            act()
            for _ in 0..<150 { spin(0.004); titles.append(frame(title)); words.append(frame(notes)) }
            return (titles, words)
        }
        for turn in 1...3 {
            for (name, view) in [("to the description", notes as UIView), ("back to the title", title)] {
                let seen = film { write(view) }
                XCTAssertTrue(view.isFirstResponder)
                for (what, frames) in [("title", seen.title), ("description", seen.notes)] {
                    let tops = frames.map(\.minY)
                    XCTAssertLessThan(tops.max()! - tops.min()!, 0.34, "\(name), turn \(turn): the \(what) went \(tops.min()!) to \(tops.max()!)")
                }
            }
        }
    }
    #endif

    private static var kept: [ModelContainer] = []

    // MARK: Where they stand

    func testTheRowStandsAtTheEdgeOfWhatOneSees() {
        let height = NotesFormatBar.height
        XCTAssertEqual(NotesFormatBar.lift(edge: 500, above: 200), 0, "all in sight")
        XCTAssertEqual(NotesFormatBar.lift(edge: height, above: 200), 0, "just")
        XCTAssertEqual(NotesFormatBar.lift(edge: height - 30, above: 200), -30, "30 pt of it are out of sight")
        XCTAssertEqual(NotesFormatBar.lift(edge: -900, above: 200), -(200 - NotesFormatBar.firstLine), "never over the first line")
        XCTAssertEqual(NotesFormatBar.lift(edge: -900, above: 20), 0, "nor over the box's top")
    }

    #if os(macOS)
    /// Presses all over the row, on each button, between them, on the two that have nothing to do outside a list and on the thin line: the
    /// caret stays where it was and the keyboard too, and each button does its work once.
    func testAPressOnTheRowNeverEndsTheWriting() throws {
        let model = Model()
        model.text = "one two"
        try open(Host(model: model))
        write(try words())
        wait { model.tools == [true] }
        spin(0.4)
        let text = try text()
        text.selection = NSRange(location: 3, length: 0)
        let box = frame(try words()), left = (600 - model.width) / 2
        let top = box.maxY + NotesBox.insets(.card).bottom
        for x in stride(from: left + 1, to: left + model.width, by: 6) {
            for y in [top + 0.5, top + 6, top + 18, top + NotesFormatBar.height - 2] {
                click(CGPoint(x: x, y: y))
                XCTAssertTrue(try isWriting(), "after a press \(x - left), \(y - top) into the row")
                XCTAssertEqual(text.selection.length, 0)
            }
        }
        XCTAssertEqual(model.exits, 0)
        // Each by itself: 28 pt wide from 5 pt in, with 9 pt of a rule after the third and the fifth.
        while let list = model.formatter.list { text.editor.press(list == .bullet ? .bullets : .numbers) }
        for style in [(NotesStyle.bold, NotesKey.bold), (.italic, .italic), (.underline, .underline)] where model.formatter.style.contains(style.0) { text.editor.press(style.1) }
        spin(0.1)
        XCTAssertEqual(model.formatter.style, [])
        func center(_ index: Int) throws -> CGPoint {
            CGPoint(x: left + 5 + 14 + 28 * CGFloat(index) + (index > 4 ? 18 : index > 2 ? 9 : 0), y: frame(try words()).maxY + NotesBox.insets(.card).bottom + 17)
        }
        for (index, style) in [NotesStyle.bold, .italic, .underline].enumerated() {
            click(try center(index))
            XCTAssertEqual(model.formatter.style, style, "button \(index + 1)")
            click(try center(index))
            XCTAssertEqual(model.formatter.style, [], "button \(index + 1) again")
        }
        click(try center(3))
        XCTAssertEqual(model.formatter.list, .bullet)
        click(try center(4))
        XCTAssertEqual(model.formatter.list, .number)
        // Only an item under another goes a level in.
        model.text = "1. one\n2. two"
        wait { text.editor.notes.text == "1.\tone\n2.\ttwo" }
        spin(0.2)
        click(try center(6))
        wait { model.text != "1. one\n2. two" }
        XCTAssertEqual(NotesText(markdown: model.text).text, "1.\tone\n\t1.\ttwo", "a level in: \(model.text)")
        click(try center(5))
        wait { model.text == "1. one\n2. two" }
        XCTAssertEqual(model.text, "1. one\n2. two", "and out")
        XCTAssertTrue(try isWriting())
    }

    /// In a page that shows only part of a long description, the row is at the lower edge of that part, over the words, and takes presses
    /// there; scrolled to the end it is at the box's own edge.
    func testInALongDescriptionTheRowIsAtTheEdgeOfWhatOneSees() throws {
        let model = Model()
        model.text = (1...14).map { "line \($0)" }.joined(separator: "\n")
        model.maxLines = 40
        model.page = 150
        try open(Host(model: model))
        let text = try text(), left = (600 - model.width) / 2
        let page = try XCTUnwrap(text.enclosingScrollView?.superview?.enclosingScrollView)
        write(try words())
        text.selection = NSRange(location: 0, length: 0)
        wait { model.tools == [true] }
        spin(0.4)
        XCTAssertEqual(page.contentView.bounds.minY, 0, accuracy: 0.5, "the caret is in sight: nothing scrolls")
        click(CGPoint(x: left + 19, y: 150 - NotesFormatBar.height / 2))
        XCTAssertEqual(model.formatter.style, .bold, "B at the page's lower edge")
        XCTAssertEqual(text.selection, NSRange(location: 0, length: 0), "and not the words under it")
        click(CGPoint(x: left + 19, y: 150 - NotesFormatBar.height / 2))
        XCTAssertEqual(model.formatter.style, [])
        // The line one writes in is never under it.
        for line in [3, 8, 14] {
            text.selection = NSRange(location: (text.string as NSString).range(of: "line \(line)").location, length: 0)
            spin(0.2)
            var actual = NSRange()
            let caret = window.convertFromScreen(text.firstRect(forCharacterRange: text.selection, actualRange: &actual))
            let bottom = window.contentView!.bounds.height - caret.minY
            XCTAssertLessThanOrEqual(bottom, 150 - NotesFormatBar.height, "line \(line) stands over the row")
            XCTAssertGreaterThan(bottom, 0)
        }
        click(CGPoint(x: left + 19, y: 150 - NotesFormatBar.height / 2 - NotesBox.outsets.bottom))
        XCTAssertEqual(model.formatter.style, .bold, "at the end, at the box's own edge")
    }

    /// The editor's own panel in a window as low as an iPad with its keyboard up: its middle scrolls, its foot stands, and the row is on the foot's
    /// upper edge, over the words that go on under it.
    func testInALowWindowTheRowStandsOnTheEditorsFoot() throws {
        let popouts = PopoutController(draftDefaults: try XCTUnwrap(UserDefaults(suiteName: "NotesBoxTests")), center: NotificationCenter(),
                                       sharedRows: SharedRows(store: { nil }))
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        let task = TaskItem(title: (1...30).map { "Pack for the trip, part \($0)" }.joined(separator: " "), notes: (1...30).map { "line \($0)" }.joined(separator: "\n"))
        container.mainContext.insert(task)
        let size = NSSize(width: 760, height: 460)
        try open(PanelBackdrop(onDismiss: {}) { TaskPopout(task: task).panelChrome() }.environment(popouts).modelContainer(container), size: size)
        let text = try text()
        write(try words())
        text.selection = NSRange(location: 0, length: 0)
        spin(0.6)
        let formatter = try XCTUnwrap(text.editor.formatter)
        XCTAssertTrue(formatter.isUp)
        let page = frame(try XCTUnwrap(text.enclosingScrollView?.superview?.enclosingScrollView))
        XCTAssertGreaterThan(frame(try words()).maxY, page.maxY, "the words go on under the foot")
        XCTAssertLessThan(page.maxY, size.height - ConfirmPill.height, "which is in the window")
        // B, under the box's icon.
        let bold = CGPoint(x: (size.width - PanelBackdrop<EmptyView>.width) / 2 + HITSpacing.l + EditorMetrics.inset + EditorMetrics.iconColumn / 2,
                           y: page.maxY - NotesFormatBar.height / 2)
        click(bold)
        XCTAssertEqual(formatter.style, .bold)
        click(bold)
        XCTAssertEqual(formatter.style, [])
        XCTAssertTrue(try isWriting())
    }

    /// The card in a list, near the window's foot. There the list makes room for the buttons, by what is missing and no more, and only the
    /// first time: from then on the title and the words stand still, whichever is written in.
    func testInAListTheCardMakesRoomForTheButtonsOnce() throws {
        let stage = try MacListStage(tasks: 40)
        defer { stage.close() }
        stage.scrollToTheFoot()
        stage.popouts.openQuickAdd(.today, placement: .inline("list"))
        var draft = QuickAddDraft(context: .today, text: "Pack for the trip")
        draft.reveal(.description)
        draft.notes = "one"
        QuickAddDraftStore.save(draft, card: try XCTUnwrap(stage.popouts.state.quickAdd?.id), to: stage.popouts.draftDefaults)
        stage.wait(1)
        let notes = try XCTUnwrap(stage.views(NotesScrollView.self).first), title = try XCTUnwrap(stage.views(HighlightNSTextView.self).first)
        func bottom() -> CGFloat { (stage.seen(stage.addRow)?.bottom ?? 0) - 13 - ListMetrics.addRowRoom }
        for turn in 1...3 {
            for (name, view) in [("the description", notes.documentView!), ("the title", title as NSView)] {
                let film = stage.film(["notes": notes, "title": title], for: 0.7) { stage.window.makeFirstResponder(view) }
                XCTAssertTrue(stage.window.firstResponder === view)
                for what in ["notes", "title"] {
                    let tops = film.tops(what), way = tops.max()! - tops.min()!
                    XCTAssertLessThanOrEqual(way, turn == 1 && name == "the description" ? NotesFormatBar.height + 0.5 : 0.5, "turn \(turn), to \(name): \(what) went \(way)")
                    XCTAssertTrue(tops == tops.sorted(by: >) || tops == tops.sorted(), "turn \(turn), to \(name): \(what) in one direction")
                }
                XCTAssertLessThanOrEqual(bottom(), stage.content.bounds.height - HITSpacing.l + 0.5, "all of the card is in sight")
            }
        }
    }
    #endif

    // MARK: Quick add's foot

    /// Two lines, one, and on the way: as tall as both, as the taller, and between; the buttons at the lower right corner all the while.
    func testTheFootGoesFromTwoLinesToOne() throws {
        final class Places { var of: [String: CGRect] = [:] }
        let places = Places()
        struct Foot: View {
            let together: CGFloat, name: String, places: Places
            var body: some View {
                QuickAddFoot(together: together, gap: 8) {
                    Color.gray.frame(height: 32).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("foot")) } action: { places.of["\(name) chips"] = $0 }
                    Color.gray.frame(width: 112, height: 48)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("foot")) } action: { places.of["\(name) buttons"] = $0 }
                }
                .coordinateSpace(.named("foot"))
                .onGeometryChange(for: CGSize.self) { $0.size } action: { places.of[name] = CGRect(origin: .zero, size: $0) }
                .frame(width: 337)
            }
        }
        try open(VStack { ForEach([0, 0.5, 1], id: \.self) { Foot(together: $0, name: "\($0)", places: places) } })
        func same(_ a: CGRect?, _ b: CGRect, _ words: String = "", line: UInt = #line) {
            guard let a else { return XCTFail("never laid out \(words)", line: line) }
            // An iPhone's screen lays out in thirds of a point.
            for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: 0.34, words, line: line) }
        }
        XCTAssertEqual(places.of["0.0"]?.height ?? 0, 88, accuracy: 0.34)
        XCTAssertEqual(places.of["0.5"]?.height ?? 0, 68, accuracy: 0.34)
        XCTAssertEqual(places.of["1.0"]?.height ?? 0, 48, accuracy: 0.34, "40 pt less: as much as the description's buttons take on the iPhone")
        same(places.of["0.0 chips"], CGRect(x: 0, y: 0, width: 337, height: 32))
        same(places.of["1.0 chips"], CGRect(x: 0, y: 8, width: 337 - 112 - 8, height: 32), "in the middle of the line, 8 pt off the ×")
        for name in ["0.0", "0.5", "1.0"] {
            XCTAssertEqual(places.of["\(name) buttons"]?.maxX ?? 0, 337, accuracy: 0.34)
            XCTAssertEqual(places.of["\(name) buttons"]?.maxY ?? 0, places.of[name]?.height ?? -1, accuracy: 0.34, "\(name): the pill stays")
        }
    }
}
