import XCTest
import SwiftUI
import Observation
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import HITListCore
@testable import HITList

/// Brief 220 (George, 2026-12-26: "the keyboard kept bobbing up and down based on the current focus"; "a fast typing
/// fix"): the title gives the keyboard up when another field takes it, and never takes an update drawn before its last
/// keys for the owner changing its text.
@MainActor
final class EditorSteadyFieldTests: XCTestCase {
    /// The editor's two fields as `TaskPopout` holds them: the title with its caret told to the owner, and the description
    /// under it (`NotesField`; SwiftUI's own field until round 44).
    @Observable
    final class Model {
        var title = "Read the article"
        var notes = ""
        var titleFocused = false
        var asksNotes = 0
        var caret: Int?
        var unrelated = 0
        /// Every text the owner was ever given by the title, in order.
        var heard: [String] = []
        /// What the owner does with a text it is given (the Mac's Return, a chip): nil keeps it.
        var submits = 0
        var onSubmit: () -> Void = {}
    }

    struct Host: View {
        @Bindable var model: Model
        @State private var notesFocused = false
        @State private var formatter = NotesFormatter()

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                TokenHighlightField(placeholder: "Task name", text: $model.title, tokens: [], priority: .p4,
                                    focus: $model.titleFocused, bordered: false, onCaretChange: { model.caret = $0 },
                                    onSubmit: { model.submits += 1; model.onSubmit() })
                NotesField(placeholder: "Description", text: $model.notes, focus: $notesFocused, formatter: formatter, onSubmit: {})
                // As the editor's reminder list does: something drawn from the caret, moving in an animation of its own.
                if model.caret != nil { Text("caret \(model.caret ?? 0)").transition(.opacity) }
                Text("\(model.unrelated)")
            }
            .animation(.easeOut(duration: 0.15), value: model.caret)
            .frame(width: 320)
            .onChange(of: model.asksNotes) { _, _ in notesFocused = true }
            .onChange(of: model.title) { _, new in model.heard.append(new) }
        }
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    #if os(iOS)
    @MainActor
    private struct Hosted {
        let window: UIWindow
        let title: HighlightUITextView
        /// The description's text view.
        var notes: UIView? { EditorSteadyFieldTests.all(UITextView.self, in: window).first { !($0 is HighlightUITextView) } }
        func close() { window.isHidden = true; window.rootViewController = nil }
    }

    private static func all<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
    }

    private func host(_ model: Model) throws -> Hosted {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        var title: HighlightUITextView?
        spin(2) { title = Self.all(HighlightUITextView.self, in: window).first; return (title?.bounds.width ?? 0) > 0 }
        return Hosted(window: window, title: try XCTUnwrap(title))
    }

    private func titleHasKeyboard(_ hosted: Hosted) -> Bool { hosted.title.isFirstResponder }
    private func notesHaveKeyboard(_ hosted: Hosted) -> Bool { hosted.notes?.isFirstResponder ?? false }
    private func takeTitle(_ hosted: Hosted) { hosted.title.becomeFirstResponder() }
    private func takeNotes(_ hosted: Hosted) { hosted.notes?.becomeFirstResponder() }
    private func type(_ hosted: Hosted, _ text: String) { hosted.title.insertText(text) }
    private func text(_ hosted: Hosted) -> String { hosted.title.text }
    private func caret(_ hosted: Hosted, at offset: Int) { hosted.title.selectedRange = NSRange(location: offset, length: 0) }
    /// Letters in the text view that its delegate has not been told of.
    private func putWithoutTelling(_ hosted: Hosted, _ words: String) {
        let view = hosted.title
        view.textStorage.append(NSAttributedString(string: words, attributes: view.style.attributes))
        view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
    }
    #else
    @MainActor
    private struct Hosted {
        let window: NSWindow
        let title: HighlightNSTextView
        func close() { window.contentView = nil; window.orderOut(nil); window.close() }
    }

    private static func first(in view: NSView) -> HighlightNSTextView? {
        (view as? HighlightNSTextView) ?? view.subviews.lazy.compactMap { first(in: $0) }.first
    }

    private static func notes(in view: NSView) -> NotesNSTextView? {
        (view as? NotesNSTextView) ?? view.subviews.lazy.compactMap { notes(in: $0) }.first
    }

    private func host(_ model: Model) throws -> Hosted {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.makeKeyAndOrderFront(nil)
        var title: HighlightNSTextView?
        spin(2) { title = window.contentView.flatMap(Self.first); return (title?.bounds.width ?? 0) > 0 }
        return Hosted(window: window, title: try XCTUnwrap(title))
    }

    private func titleHasKeyboard(_ hosted: Hosted) -> Bool { hosted.window.firstResponder === hosted.title }
    private func notesHaveKeyboard(_ hosted: Hosted) -> Bool {
        guard let editor = hosted.window.firstResponder as? NSText, editor !== hosted.title else { return false }
        return true
    }
    private func takeTitle(_ hosted: Hosted) { hosted.window.makeFirstResponder(hosted.title) }
    private func takeNotes(_ hosted: Hosted) {
        if let notes = hosted.window.contentView.flatMap(Self.notes) { hosted.window.makeFirstResponder(notes) }
    }
    private func type(_ hosted: Hosted, _ text: String) {
        hosted.title.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    private func text(_ hosted: Hosted) -> String { hosted.title.string }
    private func caret(_ hosted: Hosted, at offset: Int) { hosted.title.setSelectedRange(NSRange(location: offset, length: 0)) }
    private func putWithoutTelling(_ hosted: Hosted, _ words: String) {
        let view = hosted.title
        view.textStorage?.append(NSAttributedString(string: words, attributes: view.style.attributes))
        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
    }
    #endif

    // MARK: The keyboard goes where it was sent

    /// The title has the keyboard (a tap), then the description is asked for (its pill): it gets the keyboard and
    /// keeps it. On 0.9.23 the title took it back within a tenth of a second.
    func testTheDescriptionKeepsTheKeyboardItWasGiven() throws {
        let model = Model()
        let hosted = try host(model)
        defer { hosted.close() }
        for round in 0..<4 {
            takeTitle(hosted)
            spin(1) { model.titleFocused }
            XCTAssertTrue(titleHasKeyboard(hosted), "round \(round): the title has it")
            spin(0.2)
            if round % 2 == 0 { model.asksNotes += 1 } else { takeNotes(hosted) } // its pill; a tap in it
            spin(1) { notesHaveKeyboard(hosted) }
            spin(0.5)
            XCTAssertTrue(notesHaveKeyboard(hosted), "round \(round): the description keeps it")
            XCTAssertFalse(titleHasKeyboard(hosted), "round \(round): the title let go")
            XCTAssertFalse(model.titleFocused, "round \(round): and its owner knows")
        }
    }

    /// Typing in the description never brings the title's keyboard back, whatever else is drawn again.
    func testTypingInTheDescriptionLeavesTheTitleAlone() throws {
        let model = Model()
        let hosted = try host(model)
        defer { hosted.close() }
        takeTitle(hosted)
        spin(1) { model.titleFocused }
        takeNotes(hosted)
        spin(1) { notesHaveKeyboard(hosted) } // on a slow machine the title lets go a moment later
        for i in 0..<6 {
            model.notes += "\(i)"
            model.unrelated += 1
            spin(0.06)
        }
        spin(0.4)
        XCTAssertTrue(notesHaveKeyboard(hosted))
        XCTAssertFalse(titleHasKeyboard(hosted))
    }

    // MARK: Whose text it is

    func testOnlyTheOwnersOwnTextIsTaken() {
        var a = TextAgreement()
        XCTAssertEqual(a.read("Call Sam", shown: ""), .owners, "the task's title into a new field")
        a.agree("Call Sam")
        XCTAssertEqual(a.read("Call Sam", shown: "Call Sam !"), .older, "keys the view has not told yet are kept")
        XCTAssertEqual(a.settle(owner: "Call Sam", shown: "Call Sam !"), .tellOwner, "and told")
        a.tell("Call Sam !")
        a.tell("Call Sam !3")
        XCTAssertEqual(a.read("Call Sam !", shown: "Call Sam !3"), .older, "an update from before the last key")
        XCTAssertEqual(a.settle(owner: "Call Sam !3", shown: "Call Sam !3"), .nothing, "the owner had it all along")
        XCTAssertEqual(a.read("Call Sam !", shown: "Call Sam !3"), .older, "and another such update may still come")
        XCTAssertEqual(a.read("Call Sam !3", shown: "Call Sam !3"), .inStep)
        XCTAssertEqual(a.agreed, "Call Sam !3")
        XCTAssertEqual(a.told, [])
        XCTAssertEqual(a.read("Call Sam !30 min before ", shown: "Call Sam !3"), .owners, "a pick from the reminder list")
        XCTAssertEqual(a.read("Call Sam", shown: "Call Sam !3"), .owners, "a chip took the phrase out, back to an older title")
    }

    /// The owner that was told and decided otherwise wins, though it goes back to a text already seen (a card that
    /// empties for the next task before the field was ever drawn again).
    func testAnOwnerThatWasToldAndClearedTheTextWins() {
        var a = TextAgreement("")
        for text in ["a", "ab", "abc"] { a.tell(text) }
        XCTAssertEqual(a.read("", shown: "abc"), .older)
        XCTAssertEqual(a.settle(owner: "abc", shown: "abc"), .nothing, "not cleared after all")
        XCTAssertEqual(a.settle(owner: "", shown: "abc"), .takeOwners)
    }

    func testTheMemoryOfWhatWasToldIsBounded() {
        var a = TextAgreement("")
        for i in 0..<500 { a.tell("text \(i)") }
        XCTAssertEqual(a.told.count, TextAgreement.limit)
        XCTAssertEqual(a.told.last, "text 499")
    }

    // MARK: No key is lost

    /// Keys that are in the field before its owner has heard of them (an iPhone's keyboard, for a moment), and an update
    /// for some other reason lands then: the keys stay and reach the owner. 0.9.23 wrote the owner's older text over them.
    func testAnUpdateThatLandsBeforeTheOwnerHeardTakesNoKeyAway() throws {
        let model = Model()
        model.title = "Call Sam"
        let hosted = try host(model)
        defer { hosted.close() }
        takeTitle(hosted)
        spin(1) { model.titleFocused }
        putWithoutTelling(hosted, " !3")
        model.unrelated += 1
        spin(3) { model.title == "Call Sam !3" }
        XCTAssertEqual(text(hosted), "Call Sam !3", "the keys stay in the field")
        XCTAssertEqual(model.title, "Call Sam !3", "and reach its owner")
        type(hosted, "0mb")
        spin(3) { model.title == "Call Sam !30mb" }
        XCTAssertEqual(text(hosted), "Call Sam !30mb")
        XCTAssertEqual(model.title, "Call Sam !30mb")
    }

    /// A title edited in its middle at speed: the caret stays where the keys go, never thrown to the end by an update that
    /// carried an older text.
    func testTheCaretStaysInTheMiddleWhileTypingFast() throws {
        for round in 0..<4 {
            let model = Model()
            model.title = "Call the dentist"
            let hosted = try host(model)
            defer { hosted.close() }
            takeTitle(hosted)
            spin(1) { model.titleFocused }
            caret(hosted, at: 5)
            for (i, key) in "back to ".map(String.init).enumerated() {
                type(hosted, key)
                withAnimation(.easeOut(duration: 0.12)) { model.unrelated += 1 }
                if (i + round) % 3 == 0 { spin(0.001) }
            }
            spin(3) { model.title == "Call back to the dentist" }
            spin(0.1)
            XCTAssertEqual(text(hosted), "Call back to the dentist", "round \(round)")
            XCTAssertEqual(model.title, "Call back to the dentist", "round \(round)")
        }
    }

    /// The owner's own change still lands, in the middle of typing too, and one that empties the text is not taken for an
    /// older one.
    func testTheOwnersChangeStillLands() throws {
        let model = Model()
        model.title = ""
        let hosted = try host(model)
        defer { hosted.close() }
        takeTitle(hosted)
        spin(1) { model.titleFocused }
        for key in "Buy milk".map(String.init) { type(hosted, key) }
        model.title = "" // the card emptied for the next task, before anything was drawn
        spin(3) { text(hosted).isEmpty }
        spin(0.1)
        XCTAssertEqual(text(hosted), "")
        XCTAssertEqual(model.title, "")
        type(hosted, "Eggs")
        spin(3) { model.title == "Eggs" }
        spin(0.1)
        model.title = "Eggs tomorrow "
        spin(3) { text(hosted) == "Eggs tomorrow " }
        XCTAssertEqual(text(hosted), "Eggs tomorrow ")
        type(hosted, "x")
        spin(3) { model.title.hasSuffix("x") }
        XCTAssertEqual(model.title, "Eggs tomorrow x", "the caret after the owner's text")
    }

    /// Keys as fast as a machine types them, with the owner drawing in an animation of its own between them (the
    /// reminder list opening on "!"): every one stays, in the field and at the owner.
    func testNoKeyIsLostHoweverFastTheyCome() throws {
        for round in 0..<6 {
            let model = Model()
            model.title = "Call Sam"
            let hosted = try host(model)
            defer { hosted.close() }
            takeTitle(hosted)
            spin(1) { model.titleFocused }
            for (i, key) in " !30mb tomorrow".map(String.init).enumerated() {
                type(hosted, key)
                // What the reminder list does as it opens, in its own transaction, before the next key.
                withAnimation(.easeOut(duration: 0.12)) { model.unrelated += 1 }
                if (i + round) % 3 == 0 { spin(0.001) }
            }
            spin(3) { model.title == "Call Sam !30mb tomorrow" }
            spin(0.1)
            XCTAssertEqual(text(hosted), "Call Sam !30mb tomorrow", "round \(round): the field")
            XCTAssertEqual(model.title, "Call Sam !30mb tomorrow", "round \(round): its owner")
        }
    }

    // MARK: Quick add's sub-task lines

    @Observable
    final class LineModel {
        var line = "Socks"
        var notes = ""
        var lineFocused = false
    }

    struct LineHost: View {
        @Bindable var model: LineModel

        var body: some View {
            VStack {
                SubtaskLineField(placeholder: "Sub-task", text: $model.line, isFocused: model.lineFocused,
                                 onFocus: { model.lineFocused = true }, onBlur: { model.lineFocused = false },
                                 onReturn: {}, onDeleteEmpty: {})
                TextField("Description", text: $model.notes).textFieldStyle(.plain)
                Text(model.notes)
            }
            .frame(width: 320)
        }
    }

    /// A sub-task line had the cursor, then the description took it: the line used to take it back at the next letter
    /// typed there, since its owner still said it was focused.
    func testALineDoesNotTakeTheKeyboardBack() throws {
        let model = LineModel()
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: LineHost(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        var fields: [UITextField] = []
        spin(2) { fields = Self.all(UITextField.self, in: window); return fields.count == 2 }
        let line = try XCTUnwrap(fields.first { $0.text == "Socks" }), notes = try XCTUnwrap(fields.first { $0.text != "Socks" })
        func hasKeyboard(_ field: UITextField) -> Bool { field.isFirstResponder }
        func take(_ field: UITextField) { field.becomeFirstResponder() }
        #else
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 200), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: LineHost(model: model))
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close() }
        var fields: [NSTextField] = []
        spin(2) { fields = Self.fields(in: window.contentView!); return fields.count == 2 }
        let line = try XCTUnwrap(fields.first { $0.stringValue == "Socks" }), notes = try XCTUnwrap(fields.first { $0.stringValue != "Socks" })
        func hasKeyboard(_ field: NSTextField) -> Bool { field.currentEditor() != nil }
        func take(_ field: NSTextField) { window.makeFirstResponder(field) }
        #endif
        model.lineFocused = true
        spin(1) { hasKeyboard(line) }
        XCTAssertTrue(hasKeyboard(line), "asked for: the line has it")
        take(notes)
        for letter in ["a", "b", "c"] {
            model.notes += letter
            spin(0.08)
        }
        spin(0.3)
        XCTAssertTrue(hasKeyboard(notes), "the description keeps it")
        XCTAssertFalse(model.lineFocused, "and the line's owner knows")
        model.lineFocused = true
        spin(1) { hasKeyboard(line) }
        XCTAssertTrue(hasKeyboard(line), "asked again: back")
    }

    #if os(macOS)
    private static func fields(in view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField, field.isEditable { return [field] }
        return view.subviews.flatMap { fields(in: $0) }
    }
    #endif

    // MARK: Where a tap puts the caret

    #if os(iOS)
    func testWhereATapPutsTheCaret() {
        let caret = CGRect(x: 100, y: 0, width: 2, height: 26)
        func outcome(_ x: CGFloat, _ before: CaretTaps.Before, uikit: NSRange, nearest: Int) -> CaretTaps.Outcome {
            CaretTaps.outcome(at: CGPoint(x: x, y: 12), before: before, selected: uikit, nearest: nearest)
        }
        func at(_ offset: Int, _ length: Int = 0) -> NSRange { NSRange(location: offset, length: length) }
        XCTAssertEqual(outcome(60, .nothing, uikit: at(8), nearest: 5), .place(5), "the first tap: from the word's edge to the letter")
        XCTAssertEqual(outcome(60, .nothing, uikit: at(5), nearest: 5), .leave, "UIKit was right already")
        XCTAssertEqual(outcome(60, .caret(caret, 11), uikit: at(8), nearest: 5), .place(5), "a tap elsewhere")
        XCTAssertEqual(outcome(130, .caret(caret, 11), uikit: at(9, 7), nearest: 14), .place(14),
                       "a tap in the word that holds the caret, which UIKit selects")
        XCTAssertEqual(outcome(104, .caret(caret, 11), uikit: at(11), nearest: 11), .leave, "on the caret at a word's edge: UIKit's menu")
        XCTAssertEqual(outcome(104, .caret(caret, 11), uikit: at(9, 7), nearest: 12), .menu(at: 11), "on a caret inside a word: back, and the menu")
        XCTAssertEqual(outcome(60, .selection, uikit: at(3, 6), nearest: 5), .leave, "on a selection: UIKit's menu for it")
        XCTAssertEqual(outcome(200, .selection, uikit: at(20), nearest: 18), .place(18), "beside a selection: it goes, the caret here")
    }

    /// Both kinds of text the app has are found from whatever view inside them was touched; a button's are not.
    func testTheTextUnderAFinger() {
        let view = UITextView(), field = UITextField(), inner = UIView(), button = UIButton()
        view.addSubview(inner)
        XCTAssertTrue(CaretTaps.textInput(under: inner) === view)
        XCTAssertTrue(CaretTaps.textInput(under: field) === field)
        XCTAssertNil(CaretTaps.textInput(under: button))
        view.isEditable = false
        XCTAssertNil(CaretTaps.textInput(under: inner), "text that only shows")
    }

    func testOneRecognizerForAWindowHoweverOftenItIsAsked() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        for _ in 0..<3 { CaretTaps.shared.install(on: window) }
        let taps = (window.gestureRecognizers ?? []).filter { $0 is CaretTaps.Tap }
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.first?.cancelsTouchesInView, false, "it takes no touch from anything")
    }
    #endif
}
