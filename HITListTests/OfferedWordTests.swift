import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A word the keyboard only offers stands in a title in gray, as if it were typed, and is nobody's until it is taken (round 45; review 247 found it
/// in descriptions). On the iPhone the title told its card of it, in quick add and in the editor, so a word was saved that nobody had written; on
/// the Mac Return over one added the task and left its words in the title.
@MainActor
final class OfferedWordTests: XCTestCase {
    @MainActor @Observable final class Card {
        var text: String
        var isFocused = false
        var unrelated = 0
        var caret: Int?
        var added: [String] = []
        /// Phrases switched off, to stay as text.
        var kept: Set<String> = []
        init(_ text: String) { self.text = text }
    }

    private struct Title: View {
        @Bindable var card: Card
        var body: some View {
            let parsed = QuickAddParser().parse(card.text, mode: .live)
            VStack(alignment: .leading) {
                TokenHighlightField(placeholder: "Task Name", text: $card.text, tokens: parsed.tokens.filter { !card.kept.contains($0.text) },
                                    priority: parsed.priority, focus: $card.isFocused, bordered: false, onDisable: { card.kept.insert($0.text) },
                                    onCaretChange: { card.caret = $0 },
                                    onSubmit: { card.added.append(card.text); card.text = "" })
                Text("\(card.unrelated)")
                Spacer()
            }
            .frame(width: 300)
            .padding(20)
        }
    }

    // MARK: The two platforms' hands

    #if os(iOS)
    private typealias Field = HighlightUITextView
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    private func spin(_ seconds: TimeInterval = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func open(_ card: Card) throws -> Field {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 340, height: 400)
        window.rootViewController = UIHostingController(rootView: Title(card: card))
        window.makeKeyAndVisible()
        self.window = window
        func find(_ view: UIView) -> Field? { (view as? Field) ?? view.subviews.lazy.compactMap(find).first }
        for _ in 0..<60 where find(window)?.bounds.width ?? 0 == 0 { spin() }
        let field = try XCTUnwrap(find(window))
        field.becomeFirstResponder()
        for _ in 0..<60 where !field.isFirstResponder { spin() }
        return field
    }

    private func shown(_ field: Field) -> String { field.text }
    private func type(_ words: String, into field: Field) { field.insertText(words); spin() }
    /// The keyboard's own way: marked text, and the delegate hears of it.
    private func mark(_ words: String, caret: Int, in field: Field) {
        field.setMarkedText(words, selectedRange: NSRange(location: caret, length: 0))
        field.delegate?.textViewDidChange?(field)
        spin()
    }
    private func place(_ caret: Int, in field: Field) { field.selectedRange = NSRange(location: caret, length: 0); spin() }
    private func pressReturn(_ field: Field) {
        if field.delegate?.textView?(field, shouldChangeTextIn: field.selectedRange, replacementText: "\n") != false { field.insertText("\n") }
        spin(0.1)
    }
    private func leave(_ field: Field) { field.resignFirstResponder(); spin(0.1) }
    #else
    private typealias Field = HighlightNSTextView
    private var window: NSWindow?

    override func tearDown() async throws {
        window?.contentView = nil
        window?.close()
        window = nil
    }

    private func spin(_ seconds: TimeInterval = 0.05) { EventLoop.wait(seconds) }

    private func open(_ card: Card) throws -> Field {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 340, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Title(card: card))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        func find(_ view: NSView) -> Field? { (view as? Field) ?? view.subviews.lazy.compactMap(find).first }
        for _ in 0..<60 where window.contentView.flatMap(find)?.bounds.width ?? 0 == 0 { spin() }
        let field = try XCTUnwrap(window.contentView.flatMap(find))
        window.makeFirstResponder(field)
        spin()
        return field
    }

    private func shown(_ field: Field) -> String { field.string }
    private func type(_ words: String, into field: Field) { field.insertText(words, replacementRange: NSRange(location: NSNotFound, length: 0)); spin() }
    private func mark(_ words: String, caret: Int, in field: Field) {
        field.setMarkedText(words, selectedRange: NSRange(location: caret, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        spin()
    }
    private func place(_ caret: Int, in field: Field) { field.setSelectedRange(NSRange(location: caret, length: 0)); spin() }
    private func pressReturn(_ field: Field) { field.doCommand(by: #selector(NSResponder.insertNewline(_:))); spin(0.1) }
    private func leave(_ field: Field) { window?.makeFirstResponder(nil); spin(0.1) }
    #endif

    private func offer(_ words: String, in field: Field) {
        mark(words, caret: 0, in: field)
        XCTAssertTrue(field.isOffered, "\(words) is offered")
    }

    // MARK: What the card holds

    func testAnOfferedWordIsNobodysUntilItIsTaken() throws {
        let card = Card(""), field = try open(card)
        type("Buy tow", into: field)
        offer("els", in: field)
        XCTAssertEqual(shown(field), "Buy towels", "it is seen")
        XCTAssertEqual(card.text, "Buy tow", "and is not the card's")
        XCTAssertEqual(card.caret, 7, "the caret is told all the same: a list that answers the word at it stays open")
        // The next letter brings the next offer: the letter is told, whichever of the two is heard of.
        type("e", into: field)
        offer("ls", in: field)
        XCTAssertEqual(card.text, "Buy towe")
        // The card is drawn again for something else.
        card.unrelated += 1
        spin(0.1)
        XCTAssertEqual(shown(field), "Buy towels", "it stays")
        XCTAssertEqual(card.text, "Buy towe")
        // Taken.
        type("ls ", into: field)
        XCTAssertEqual(shown(field), "Buy towels ")
        XCTAssertEqual(card.text, "Buy towels ")
    }

    func testItGoesWithTheKeyboard() throws {
        let card = Card(""), field = try open(card)
        type("Buy tow", into: field)
        offer("els", in: field)
        leave(field)
        XCTAssertEqual(shown(field), "Buy tow")
        XCTAssertEqual(card.text, "Buy tow")
    }

    /// Chips and boxes come from what is typed, and stand on their words with an offer among them.
    func testPhrasesAreReadInWhatIsTyped() throws {
        let card = Card(""), field = try open(card)
        func boxes() -> [String] { field.highlightLayout.runs.map { (shown(field) as NSString).substring(with: $0.range) } }
        type("Call mom tom", into: field)
        offer("ato soup", in: field)
        XCTAssertEqual(QuickAddParser().parse(card.text, mode: .live).tokens.map(\.text), ["tom"])
        XCTAssertEqual(boxes(), ["tom"])
        field.dropOffer()
        spin()
        XCTAssertEqual(boxes(), ["tom"])
        // In the middle of a title.
        card.text = "Call  tomorrow"
        spin(0.1)
        place(5, in: field)
        offer("mom", in: field)
        card.unrelated += 1
        spin(0.1)
        XCTAssertEqual(shown(field), "Call mom tomorrow")
        XCTAssertEqual(boxes(), ["tomorrow"])
        field.dropOffer()
        card.unrelated += 1
        spin(0.1)
        XCTAssertEqual(boxes(), ["tomorrow"])
    }

    // MARK: What goes over it

    /// Return does over an offer what it does without one: the Mac adds the task as it was typed and the title is empty for the next; on the iPhone nothing
    /// happens to the title.
    func testReturnOverAnOffer() throws {
        let card = Card(""), field = try open(card)
        type("Buy tow", into: field)
        offer("els", in: field)
        pressReturn(field)
        #if os(macOS)
        XCTAssertEqual(card.added, ["Buy tow"])
        XCTAssertEqual(shown(field), "", "ready for the next")
        type("Eggs", into: field)
        XCTAssertEqual(card.text, "Eggs", "which does not land behind the last")
        #else
        XCTAssertEqual(card.added, [])
        XCTAssertEqual(shown(field), "Buy tow")
        XCTAssertEqual(card.text, "Buy tow")
        #endif
    }

    /// The Add pill, or a chip that takes a phrase out: what the card changes is not held up by an offer.
    func testTheCardsOwnTextGoesOverAnOffer() throws {
        let card = Card(""), field = try open(card)
        type("Buy tow", into: field)
        offer("els", in: field)
        card.text = ""
        spin(0.1)
        XCTAssertEqual(shown(field), "")
        type("Eggs", into: field)
        XCTAssertEqual(card.text, "Eggs")
    }

    /// Backspace right after a box switches it off and deletes nothing, also when the keyboard has offered to go on.
    func testBackspaceOverAnOffer() throws {
        let card = Card(""), field = try open(card)
        type("Call tom", into: field)
        offer("orrow", in: field)
        #if os(macOS)
        field.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #else
        field.deleteBackward()
        #endif
        spin()
        XCTAssertEqual(shown(field), "Call tom", "the word stays, the offer goes")
        XCTAssertEqual(field.highlightLayout.runs.count, 0, "and its box is off")
    }

    // MARK: What is composed

    /// Japanese goes on as it did: its letters are the person's, an update leaves them alone, and Return is the input method's.
    func testLettersThatAreComposedAreNoOffer() throws {
        let card = Card(""), field = try open(card)
        type("Buy ", into: field)
        mark("にほん", caret: 3, in: field)
        XCTAssertFalse(field.isOffered)
        XCTAssertTrue(field.isComposingLetters)
        #if os(iOS)
        XCTAssertEqual(card.text, "Buy にほん", "told as they stand")
        #endif
        XCTAssertNil(card.caret)
        card.unrelated += 1
        spin(0.1)
        XCTAssertEqual(shown(field), "Buy にほん")
        XCTAssertTrue(field.isComposingLetters, "still being composed")
        type("日本", into: field)
        XCTAssertEqual(shown(field), "Buy 日本")
        XCTAssertEqual(card.text, "Buy 日本")
        XCTAssertFalse(field.isComposingLetters)
    }

    func testTheBoxesStepAsideForAnOffer() {
        func run(_ location: Int, _ length: Int) -> HighlightRun {
            HighlightRun(range: NSRange(location: location, length: length), color: CGColor(gray: 1, alpha: 1), words: "", switchOff: {})
        }
        func ranges(_ offer: NSRange?) -> [NSRange] { HighlightRules.placed([run(0, 3), run(5, 3), run(9, 4)], around: offer).map(\.range) }
        XCTAssertEqual(ranges(nil), [NSRange(location: 0, length: 3), NSRange(location: 5, length: 3), NSRange(location: 9, length: 4)])
        XCTAssertEqual(ranges(NSRange(location: 8, length: 5)), [NSRange(location: 0, length: 3), NSRange(location: 5, length: 3), NSRange(location: 14, length: 4)])
    }

    #if os(macOS)
    /// The whole way on the Mac: quick add, a word offered, the Return key itself.
    func testQuickAddSavesWhatWasTyped() throws {
        let stage = try MacListStage(tasks: 1)
        defer { stage.close() }
        stage.popouts.openQuickAdd(.inbox)
        for _ in 0..<60 where (try? stage.title()) == nil { stage.wait(0.05) }
        try stage.type("Buy tow")
        let title = try XCTUnwrap(stage.title() as? HighlightNSTextView)
        stage.window.makeFirstResponder(title)
        title.setMarkedText("els", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        stage.wait(0.1)
        XCTAssertEqual(title.string, "Buy towels")
        try stage.pressReturn()
        for _ in 0..<40 where try !stage.context.fetch(FetchDescriptor<TaskItem>()).contains(where: { $0.title.hasPrefix("Buy") }) { stage.wait(0.05) }
        XCTAssertEqual(try stage.context.fetch(FetchDescriptor<TaskItem>()).map(\.title).filter { $0.hasPrefix("Buy") }, ["Buy tow"])
        XCTAssertEqual((try? stage.title())?.string ?? "", "", "nothing of it stays in the card")
    }
    #endif
}
