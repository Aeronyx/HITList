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

/// The description's editor in a window of its own (round 44, brief 232; George: "should function as full mini-text editors … I just
/// tried to press return/enter to start a newline on macOS and all it did was highlight the whole box"). On the Mac its keys are key
/// events, handed to this test's own window; on the iPhone they are the calls the keyboard makes.
@MainActor
final class NotesFieldTests: XCTestCase {
    @MainActor
    @Observable
    final class Model {
        var text = ""
        var isFocused = false
        var isShown = true
        var isEditable = true
        var unrelated = 0
        var submits = 0
        var escapes = 0
        var opened: [URL] = []
        var place = NotesLook.Place.card
        var maxLines = 12
        @ObservationIgnored var heard: [String] = []
        /// What a view that came with the keyboard last read of the formatter.
        @ObservationIgnored var seen: NotesStyle?
        let formatter = NotesFormatter()
    }

    /// Stands where the buttons do and reads what they read.
    struct Lamp: View {
        let model: Model

        var body: some View {
            let _ = model.seen = model.formatter.style
            Text("\(model.formatter.style.rawValue)")
        }
    }

    struct Host: View {
        @Bindable var model: Model

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                if model.isShown {
                    NotesField(placeholder: "Description", text: $model.text, focus: $model.isFocused, formatter: model.formatter,
                               place: model.place, maxLines: model.maxLines, isEditable: model.isEditable, onExit: { model.escapes += 1 },
                               onSubmit: { model.submits += 1 })
                }
                if model.formatter.isUp { NotesFormatBar(formatter: model.formatter) }
                if model.formatter.isWriting { Lamp(model: model) }
                Text("\(model.unrelated)")
            }
            .frame(width: 320)
            .environment(\.openURL, OpenURLAction { model.opened.append($0); return .handled })
            .onChange(of: model.text) { _, new in model.heard.append(new) }
            #if os(macOS)
            .onExitCommand { model.escapes += 1 }
            #endif
        }
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        #if os(macOS)
        for _ in 0..<max(1, Int(seconds / 0.01)) where !done() { EventLoop.wait(0.01) }
        #else
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        #endif
    }

    enum Key { case enter, backspace, tab, backtab, left }

    #if os(iOS)
    @MainActor
    private struct Hosted {
        let window: UIWindow
        let view: NotesUITextView
        var hasKeyboard: Bool { view.isFirstResponder }

        func close() { window.isHidden = true; window.rootViewController = nil }
        func type(_ letter: String) { view.insertText(letter) }

        func press(_ key: Key) {
            switch key {
            case .enter: view.insertText("\n")
            case .backspace: view.deleteBackward()
            case .tab: view.editor.press(.indent)
            case .backtab: view.editor.press(.outdent)
            case .left: view.selectedRange = NSRange(location: max(view.selectedRange.location - 1, 0), length: 0)
            }
        }

        func press(_ key: NotesKey) {
            if key == .confirm { view.coordinator?.parent.onSubmit() } else { view.editor.press(key) }
        }

        /// The keyboard puts a word of its own in the place of the last `letters`.
        func correct(last letters: Int, to word: String) {
            let end = view.selectedTextRange!.end, start = view.position(from: end, offset: -letters)!
            view.replace(view.textRange(from: start, to: end)!, withText: word)
        }
    }

    static func all<V: UIView>(_ type: V.Type, in view: UIView) -> [V] { (view as? V).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }

    private func host(_ model: Model) throws -> Hosted {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        var view: NotesUITextView?
        spin(3) { view = Self.all(NotesUITextView.self, in: window).first; return (view?.bounds.width ?? 0) > 0 }
        return Hosted(window: window, view: try XCTUnwrap(view))
    }
    #else
    @MainActor
    private struct Hosted {
        let window: NSWindow
        let view: NotesNSTextView
        var hasKeyboard: Bool { window.firstResponder === view }

        func close() { window.contentView = nil; window.orderOut(nil); window.close() }

        /// A key as the window gets it: a shortcut of a view first, then the first responder.
        func send(_ characters: String, code: UInt16 = 0, plain: String? = nil, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: plain ?? characters, isARepeat: false, keyCode: code)!
            if flags.contains(.command), window.performKeyEquivalent(with: event) { return }
            window.sendEvent(event)
        }

        func type(_ letter: String) { send(letter) }

        func press(_ key: Key) {
            switch key {
            case .enter: send("\r", code: 36)
            case .backspace: send("\u{7F}", code: 51)
            case .tab: send("\t", code: 48)
            case .backtab: send("\u{19}", code: 48, .shift)
            case .left: send(String(UnicodeScalar(NSLeftArrowFunctionKey)!), code: 123, [.function, .numericPad])
            }
        }

        func press(_ key: NotesKey) {
            switch key {
            case .bold: send("b", code: 11, .command)
            case .italic: send("i", code: 34, .command)
            case .underline: send("u", code: 32, .command)
            case .strikethrough: send("X", code: 7, plain: "X", [.command, .shift])
            case .bullets: send("*", code: 28, plain: "*", [.command, .shift])
            case .numbers: send("&", code: 26, plain: "&", [.command, .shift])
            case .indent: press(Key.tab)
            case .outdent: press(Key.backtab)
            case .confirm: send("\r", code: 36, .command)
            case .pasteLetters: break
            }
        }

        func correct(last letters: Int, to word: String) {
            let caret = view.selectedRange().location
            view.insertText(word, replacementRange: NSRange(location: caret - letters, length: letters))
        }
    }

    private static func first(in view: NSView) -> NotesNSTextView? { (view as? NotesNSTextView) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }

    private func host(_ model: Model) throws -> Hosted {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.makeKeyAndOrderFront(nil)
        var view: NotesNSTextView?
        spin(3) { view = window.contentView.flatMap(Self.first); return (view?.bounds.width ?? 0) > 0 }
        return Hosted(window: window, view: try XCTUnwrap(view))
    }
    #endif

    /// A field with the keyboard and the caret at the end of `text`.
    private func writing(_ text: String = "", _ change: (Model) -> Void = { _ in }) throws -> (Model, Hosted) {
        let model = Model()
        model.text = text
        change(model)
        let hosted = try host(model)
        model.isFocused = true
        spin(3) { hosted.hasKeyboard }
        XCTAssertTrue(hosted.hasKeyboard, "the owner asked for the keyboard")
        return (model, hosted)
    }

    private func type(_ hosted: Hosted, _ words: String) {
        for letter in words { hosted.type(String(letter)); spin(0.002) }
    }

    private func select(_ hosted: Hosted, _ words: String) {
        hosted.view.selection = (hosted.view.editor.notes.text as NSString).range(of: words)
        spin(0.01)
    }

    // MARK: Return, ⌘Return, Esc

    func testReturnMakesALineAndNothingElse() throws {
        let (model, hosted) = try writing("one")
        defer { hosted.close() }
        hosted.press(.enter)
        spin(0.05)
        XCTAssertEqual(hosted.view.selection, NSRange(location: 4, length: 0), "the caret in the new line, nothing selected")
        XCTAssertEqual(model.submits, 0)
        XCTAssertTrue(hosted.hasKeyboard)
        type(hosted, "two")
        spin(1) { model.text == "one\ntwo" }
        XCTAssertEqual(model.text, "one\ntwo")
    }

    func testConfirmIsTheOwnersAndHappensOnce() throws {
        let (model, hosted) = try writing("one")
        defer { hosted.close() }
        hosted.press(NotesKey.confirm)
        spin(0.05)
        XCTAssertEqual(model.submits, 1)
        XCTAssertEqual(model.text, "one")
    }

    #if os(macOS)
    /// Told by the text itself (`NotesField.onExit`), once: on macOS 26 SwiftUI's exit command, to which this was left, did not come.
    func testEscReachesTheCard() throws {
        let (model, hosted) = try writing("one")
        defer { hosted.close() }
        hosted.send("\u{1B}", code: 53)
        spin(1) { model.escapes > 0 }
        spin(0.1)
        XCTAssertEqual(model.escapes, 1)
        XCTAssertEqual(model.text, "one")
    }
    #endif

    // MARK: Lists

    func testAListGoesOnAndEnds() throws {
        let (model, hosted) = try writing()
        defer { hosted.close() }
        type(hosted, "Bring")
        hosted.press(.enter)
        type(hosted, "- milk")
        XCTAssertEqual(hosted.view.editor.notes.text, "Bring\n•\tmilk", "a dash and a space is a list")
        XCTAssertEqual(model.formatter.list, .bullet)
        hosted.press(.enter)
        type(hosted, "eggs")
        hosted.press(.enter)
        hosted.press(.enter)
        type(hosted, "done")
        spin(0.05)
        XCTAssertEqual(hosted.view.editor.notes.text, "Bring\n•\tmilk\n•\teggs\ndone")
        XCTAssertEqual(model.text, "Bring\n- milk\n- eggs\ndone")
        XCTAssertNil(model.formatter.list)
    }

    func testNumbersCountAndLevelsGoInAndOut() throws {
        let (model, hosted) = try writing()
        defer { hosted.close() }
        type(hosted, "1. one")
        hosted.press(.enter)
        type(hosted, "two")
        hosted.press(.enter)
        hosted.press(.tab)
        type(hosted, "in")
        hosted.press(.enter)
        hosted.press(.backtab)
        type(hosted, "three")
        spin(0.05)
        XCTAssertEqual(hosted.view.editor.notes.text, "1.\tone\n2.\ttwo\n\t1.\tin\n3.\tthree")
        XCTAssertEqual(NotesText(markdown: model.text).text, hosted.view.editor.notes.text, "and so it is read again")
        // Backspace at the start of the words takes the marker, not a letter.
        hosted.view.selection = (hosted.view.editor.notes.text as NSString).range(of: "three")
        hosted.view.selection.length = 0
        spin(0.02)
        hosted.press(.backspace)
        XCTAssertEqual(hosted.view.editor.notes.text, "1.\tone\n2.\ttwo\n\t1.\tin\nthree")
    }

    func testTabOutsideAListTypesNothing() throws {
        let (_, hosted) = try writing("words")
        defer { hosted.close() }
        hosted.press(.tab)
        hosted.press(.backtab)
        XCTAssertEqual(hosted.view.editor.notes.text, "words")
        XCTAssertTrue(hosted.hasKeyboard)
    }

    func testTheCaretStaysOutOfAMarker() throws {
        let (_, hosted) = try writing("above\n- item")
        defer { hosted.close() }
        XCTAssertEqual(hosted.view.editor.notes.text, "above\n•\titem")
        hosted.view.selection = NSRange(location: 8, length: 0)
        spin(0.02)
        hosted.press(.left)
        spin(0.02)
        XCTAssertEqual(hosted.view.selection, NSRange(location: 5, length: 0), "left of an item's first letter is the line above")
        hosted.view.selection = NSRange(location: 6, length: 0)
        spin(0.02)
        XCTAssertEqual(hosted.view.selection, NSRange(location: 8, length: 0), "a click on the dot is the start of its words")
    }

    #if os(macOS)
    /// ⌥⌫ and ⌘⌫ take words and never cut a marker; ⌦ at a line's end joins the next item without its dot.
    func testDeletingByWordAndLineLeavesTheMarker() throws {
        let (_, hosted) = try writing("above\n- one two")
        defer { hosted.close() }
        hosted.view.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
        XCTAssertEqual(hosted.view.editor.notes.text, "above\n•\t")
        hosted.view.doCommand(by: #selector(NSResponder.deleteWordBackward(_:)))
        XCTAssertEqual(hosted.view.editor.notes.text, "above\n", "in an empty item it is Backspace")
        let (_, other) = try writing("above\n- one")
        defer { other.close() }
        other.view.selection = NSRange(location: 5, length: 0)
        other.view.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        XCTAssertEqual(other.view.editor.notes.text, "aboveone")
    }
    #endif

    // MARK: Styles

    func testStylesByTheKeys() throws {
        let (model, hosted) = try writing("one two three")
        defer { hosted.close() }
        for (word, key, mark) in [("one", NotesKey.bold, "**one** two three"), ("two", .italic, "**one** *two* three"),
                                  ("three", .underline, "**one** *two* <u>three</u>")] {
            select(hosted, word)
            hosted.press(key)
            spin(0.03)
            XCTAssertEqual(model.text, mark)
        }
        XCTAssertEqual(hosted.view.editor.notes.text, "one two three", "never a mark on the screen")
        select(hosted, "one")
        XCTAssertEqual(model.formatter.style, .bold)
        hosted.press(NotesKey.bold)
        hosted.press(NotesKey.strikethrough)
        spin(0.03)
        XCTAssertEqual(model.text, "~~one~~ *two* <u>three</u>")
    }

    /// A click into a bold word brings the keyboard and the caret in one event, and the buttons that come with them say bold. (Seen in a
    /// picture of the editor: they came unlit and stayed so until the next move.)
    func testTheButtonsComeLit() throws {
        let model = Model()
        model.text = "one **two** three"
        let hosted = try host(model)
        defer { hosted.close() }
        #if os(macOS)
        hosted.window.makeFirstResponder(hosted.view)
        #else
        hosted.view.becomeFirstResponder()
        #endif
        hosted.view.selection = NSRange(location: 6, length: 0)
        spin(1) { model.seen == .bold }
        XCTAssertEqual(model.formatter.style, .bold)
        XCTAssertEqual(model.seen, .bold)
    }

    /// With nothing selected a style is for what is typed next, and typing goes back to plain when it is switched off.
    func testAStyleForWhatIsTypedNext() throws {
        let (model, hosted) = try writing()
        defer { hosted.close() }
        type(hosted, "a ")
        hosted.press(NotesKey.bold)
        XCTAssertTrue(model.formatter.style.contains(.bold))
        type(hosted, "bold")
        hosted.press(NotesKey.bold)
        type(hosted, " word")
        spin(0.05)
        XCTAssertEqual(model.text, "a **bold** word")
        type(hosted, " and **this** too")
        spin(0.05)
        XCTAssertEqual(hosted.view.editor.notes.text, "a bold word and this too", "the marks typed by hand")
        XCTAssertEqual(model.text, "a **bold** word and **this** too")
    }

    func testEveryLetterLooksAsItsStyleSays() throws {
        let (_, hosted) = try writing("plain **bold** *slanted* <u>under</u> ~~gone~~ `code` [words](https://example.org)\n1. first\n    - second")
        defer { hosted.close() }
        let view = hosted.view, look = view.editor.look, storage = view.editor.stack.storage
        func attribute(_ key: NSAttributedString.Key, _ word: String) -> Any? {
            storage.attribute(key, at: (storage.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        XCTAssertEqual(attribute(.font, "plain") as? HighlightPlatformFont, look.font)
        XCTAssertEqual(attribute(.font, "bold") as? HighlightPlatformFont, look.boldFont)
        XCTAssertNotNil(attribute(.obliqueness, "slanted"))
        XCTAssertNotNil(attribute(.underlineStyle, "under"))
        XCTAssertNotNil(attribute(.strikethroughStyle, "gone"))
        XCTAssertEqual(attribute(.font, "code") as? HighlightPlatformFont, look.codeFont)
        XCTAssertEqual(attribute(.foregroundColor, "words") as? HighlightPlatformColor, look.tint)
        let one = attribute(.paragraphStyle, "first") as? NSParagraphStyle, inner = attribute(.paragraphStyle, "second") as? NSParagraphStyle
        XCTAssertEqual(one?.headIndent ?? 0, look.step, "a wrapped line hangs under the words")
        XCTAssertEqual(inner?.headIndent ?? 0, look.step * 2)
    }

    /// A description that begins with a bold word stays as it is however often its card is drawn.
    func testDrawingTheCardAgainChangesNoLetter() throws {
        XCTAssertEqual(NotesLook.current(.card, typeSize: .large), NotesLook.current(.card, typeSize: .large))
        let (model, hosted) = try writing("**Bold** first\n- one")
        defer { hosted.close() }
        let before = NSAttributedString(attributedString: hosted.view.editor.stack.storage)
        XCTAssertEqual(before.attribute(.font, at: 0, effectiveRange: nil) as? HighlightPlatformFont, hosted.view.editor.look.boldFont)
        XCTAssertEqual(before.attribute(.font, at: 6, effectiveRange: nil) as? HighlightPlatformFont, hosted.view.editor.look.font)
        for _ in 0..<3 {
            model.unrelated += 1
            spin(0.03)
        }
        XCTAssertEqual(NSAttributedString(attributedString: hosted.view.editor.stack.storage), before)
    }

    /// An empty description's caret is as tall as the letters to come. (Seen on the iPhone: 12 pt high beside 16 pt words.)
    func testTheCaretOfAnEmptyDescriptionIsItsLettersHeight() throws {
        for place in [NotesLook.Place.card, .box] {
            let (_, hosted) = try writing { $0.place = place }
            defer { hosted.close() }
            XCTAssertEqual(hosted.view.typingAttributes[.font] as? HighlightPlatformFont, hosted.view.editor.look.font)
            #if os(iOS)
            let caret = hosted.view.caretRect(for: hosted.view.beginningOfDocument)
            XCTAssertEqual(caret.height, hosted.view.editor.look.font.lineHeight, accuracy: 1.5)
            XCTAssertEqual(caret.minY, 0, accuracy: 1)
            #endif
        }
    }

    /// The words of a list stand on one edge, whatever the numbers.
    func testTheWordsOfALongListStandOnOneEdge() throws {
        let (_, hosted) = try writing((1...12).map { "\($0). item" }.joined(separator: "\n"))
        defer { hosted.close() }
        let storage = hosted.view.editor.stack.storage, text = storage.string as NSString
        var edges: Set<CGFloat> = [], at = 0
        while at < text.length {
            let line = text.paragraphRange(for: NSRange(location: at, length: 0))
            edges.insert((storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as! NSParagraphStyle).headIndent)
            at = NSMaxRange(line)
        }
        XCTAssertEqual(edges.count, 1, "\(edges)")
        XCTAssertGreaterThan(edges.first ?? 0, hosted.view.editor.look.step, "wider than a bullet's, for the 12")
    }

    // MARK: Undo

    /// Typing, a list, Return, a correction, bold, a deletion, a paste: Undo goes back through every state, the words, their look and
    /// the selection, and Redo forward again. On the iPhone UIKit's own history could not (`NotesHistory`).
    func testUndoAndRedoReturnEveryStateExactly() throws {
        let (model, hosted) = try writing("First **line**")
        defer { hosted.close() }
        let editor = hosted.view.editor
        struct State: Equatable { var notes: NotesText; var selection: NSRange; var markdown: String }
        func state() -> State { State(notes: editor.notes, selection: hosted.view.selection, markdown: editor.markdown) }
        var states = [state()]
        func step(_ what: () -> Void) {
            what()
            spin(0.02)
            states.append(state())
        }
        step { hosted.press(.enter); type(hosted, "Bring -") }
        for _ in 0..<7 { hosted.press(.backspace) }
        states.append(state())
        step { type(hosted, "- ") }
        step { type(hosted, "milk") }
        step { hosted.press(.enter) }
        step { type(hosted, "egsg") }
        step { hosted.correct(last: 4, to: "eggs") }
        step { type(hosted, " x") }
        step { hosted.press(.backspace); hosted.press(.backspace) }
        step { select(hosted, "milk"); hosted.press(NotesKey.bold) }
        step { type(hosted, "bread") }
        step { hosted.press(.tab) }
        step { editor.insert(NotesText(markdown: "*two*\n- three")) }
        step { hosted.press(NotesKey.numbers) }
        let last = state(), texts = states.map(\.notes)
        XCTAssertTrue(texts.contains { $0.text.contains("•\tmilk\n•\teggs") }, "\(texts.map(\.text))")
        var seen: [State] = []
        while editor.history.undoManager.canUndo, seen.count < 100 {
            editor.history.undoManager.undo()
            spin(0.01)
            seen.append(state())
        }
        XCTAssertEqual(seen.last?.notes, states[0].notes)
        XCTAssertEqual(seen.last?.selection, states[0].selection, "the caret where it was")
        XCTAssertEqual(seen.last?.markdown, "First **line**", "back to the very bytes")
        XCTAssertEqual(model.text, "First **line**")
        for (index, notes) in texts.enumerated().dropLast() where notes != last.notes {
            XCTAssertTrue(seen.contains { $0.notes == notes }, "through state \(index): \(notes.text.debugDescription)")
        }
        XCTAssertTrue(seen.contains { $0.notes.text.hasSuffix("\n- ") }, "the letters as they were typed, before they were a list")
        var forward = 0
        var back = Array(seen.dropLast().reversed())
        while editor.history.undoManager.canRedo, forward < 100 {
            editor.history.undoManager.redo()
            spin(0.01)
            forward += 1
            if !back.isEmpty { XCTAssertEqual(state().notes, back.removeFirst().notes, "redo \(forward)") }
        }
        XCTAssertEqual(state().notes, last.notes)
        XCTAssertEqual(state().markdown, last.markdown)
        XCTAssertEqual(state().selection, last.selection)
        spin(0.05)
        XCTAssertEqual(model.text, last.markdown)
    }

    // MARK: What is stored

    static let everything = """
        Plan for **Saturday**:
        * Tickets, _printed_
          * one each
        1) Meet at <u>noon</u>
        1) Call [the desk](https://example.org/desk), then 5*3 = 15 and snake_case_name

        See https://example.org/map
        """

    /// Opened, written in, left: a description nobody changed keeps every byte, and one line changed is one line changed.
    func testOnlyWhatIsChangedIsWritten() throws {
        let (model, hosted) = try writing(Self.everything)
        defer { hosted.close() }
        model.unrelated += 1
        spin(0.05)
        XCTAssertEqual(model.heard, [], "opened: nothing said")
        type(hosted, "x")
        hosted.press(.backspace)
        spin(0.05)
        XCTAssertEqual(model.text, Self.everything, "a letter typed and taken out again")
        model.isFocused = false
        spin(0.1)
        XCTAssertEqual(model.text, Self.everything)
        model.isFocused = true
        spin(0.5) { hosted.hasKeyboard }
        hosted.view.selection = NSRange(location: 4, length: 0)
        spin(0.02)
        type(hosted, "!")
        spin(0.05)
        XCTAssertEqual(model.text, Self.everything.replacingOccurrences(of: "Plan for", with: "Plan! for"))
    }

    /// An update drawn before the last keys never takes one away, and the owner's own change still lands.
    func testNoKeyIsLostAndTheOwnersChangeLands() throws {
        let (model, hosted) = try writing()
        defer { hosted.close() }
        for (index, letter) in "- call Sam about the lease".enumerated() {
            hosted.type(String(letter))
            withAnimation(.easeOut(duration: 0.12)) { model.unrelated += 1 }
            if index % 3 == 0 { spin(0.001) }
        }
        spin(1) { model.text == "- call Sam about the lease" }
        XCTAssertEqual(model.text, "- call Sam about the lease")
        XCTAssertEqual(hosted.view.editor.notes.text, "•\tcall Sam about the lease")
        model.text = "Other **words**"
        spin(1) { hosted.view.editor.notes.text == "Other words" }
        XCTAssertEqual(hosted.view.editor.notes.text, "Other words")
        XCTAssertFalse(hosted.view.editor.history.undoManager.canUndo, "a text of the owner's has no history")
    }

    // MARK: Paste

    private func styled(_ make: (NSMutableAttributedString) -> Void) -> Data {
        let text = NSMutableAttributedString(string: "Bring milk, eggs and tea", attributes: [.font: HighlightPlatformFont(name: "Helvetica", size: 30)!,
                                                                                         .foregroundColor: HighlightPlatformColor.red])
        make(text)
        return try! text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    func testStyledTextKeepsItsStylesAndNothingElse() throws {
        let data = styled { text in
            text.addAttribute(.font, value: HighlightPlatformFont(name: "Helvetica-Bold", size: 30)!, range: NSRange(location: 6, length: 4))
            text.addAttribute(.underlineStyle, value: 1, range: NSRange(location: 12, length: 4))
            text.addAttribute(.link, value: URL(string: "https://example.org/tea")!, range: NSRange(location: 21, length: 3))
        }
        let read = NotesPasteboard.notes(try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))
        XCTAssertEqual(read.markdown(over: ""), "Bring **milk**, <u>eggs</u> and [tea](https://example.org/tea)")
        let (model, hosted) = try writing("Today: ")
        defer { hosted.close() }
        hosted.view.editor.insert(read)
        spin(0.05)
        XCTAssertEqual(model.text, "Today: Bring **milk**, <u>eggs</u> and [tea](https://example.org/tea)")
        let font = hosted.view.editor.stack.storage.attribute(.font, at: 10, effectiveRange: nil) as? HighlightPlatformFont
        XCTAssertEqual(font, hosted.view.editor.look.font, "the field's own letters, not 30 pt red Helvetica")
    }

    func testAStyledListIsAList() throws {
        // As TextEdit and Safari write one.
        let rtf = #"""
            {\rtf1\ansi{\fonttbl\f0\fswiss Helvetica;}{\*\listtable{\list\listtemplateid1\listhybrid{\listlevel\levelnfc23\levelnfcn23\leveljc0\leveljcn0\levelfollow0\levelstartat1\levelspace360\levelindent0{\*\levelmarker \{disc\}}{\leveltext\leveltemplateid1\'01\uc0\u8226 ;}{\levelnumbers;}\fi-360\li720\lin720 }{\listname ;}\listid1}}
            {\*\listoverridetable{\listoverride\listid1\listoverridecount0\ls1}}
            \pard\tx220\tx720\li720\fi-720\ls1\ilvl0\f0\fs24 {\listtext\t\uc0\u8226 \t}milk\
            {\listtext\t\uc0\u8226 \t}\b eggs\b0 }
            """#
        let read = NotesPasteboard.notes(try NSAttributedString(data: Data(rtf.utf8), options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                                documentAttributes: nil))
        XCTAssertEqual(read.text, "•\tmilk\n•\teggs")
        XCTAssertEqual(read.markdown(over: ""), "- milk\n- **eggs**")
    }

    #if os(macOS)
    /// ⌘Z by the responder's own command, as the Edit menu sends it; and the menu on a right click has the styles and none of the
    /// system's fonts.
    func testTheMenusCommands() throws {
        let (_, hosted) = try writing("one [two](https://example.org/two)")
        defer { hosted.close() }
        type(hosted, "!")
        // What the app's own Edit menu sends, and to whom.
        let edit = try XCTUnwrap(NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.items.contains { $0.keyEquivalent == "z" } })
        let item = try XCTUnwrap(edit.items.first { $0.keyEquivalent == "z" })

        XCTAssertTrue(hosted.view.validateUserInterfaceItem(item))
        XCTAssertTrue(hosted.view.tryToPerform(try XCTUnwrap(item.action), with: item))
        XCTAssertEqual(hosted.view.editor.notes.text, "one two")
        XCTAssertTrue(hosted.view.tryToPerform(#selector(NotesNSTextView.redo(_:)), with: nil))
        XCTAssertEqual(hosted.view.editor.notes.text, "one two!")
        let layout = hosted.view.editor.stack.layoutManager
        let two = layout.boundingRect(forGlyphRange: NSRange(location: 5, length: 1), in: hosted.view.editor.stack.container)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: hosted.view.convert(NSPoint(x: two.midX, y: two.midY), to: nil),
                                                     modifierFlags: [], timestamp: 0, windowNumber: hosted.window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1))
        let titles = try XCTUnwrap(hosted.view.menu(for: event)).items.map(\.title)
        XCTAssertEqual(Array(titles.prefix(2)), ["Open Link", "Copy Link"])
        XCTAssertTrue(titles.contains("Format"), "\(titles)")
        XCTAssertFalse(titles.contains("Font") || titles.contains("Layout Orientation"), "\(titles)")
        XCTAssertEqual(hosted.view.accessibilityCustomActions()?.map(\.name), ["Open “two”"])
    }

    /// Through a pasteboard of the test's own: George's is not touched.
    func testCopyAndPasteOnAPasteboard() throws {
        let board = NSPasteboard(name: .init("hitlist-notes-test-\(UUID())"))
        defer { board.releaseGlobally() }
        let (model, hosted) = try writing()
        defer { hosted.close() }
        board.clearContents()
        board.setString("- one\n- **two**", forType: .string)
        XCTAssertTrue(hosted.view.readSelection(from: board, type: .string))
        spin(0.05)
        XCTAssertEqual(hosted.view.editor.notes.text, "•\tone\n•\ttwo", "Markdown is read")
        hosted.view.selection = NSRange(location: 0, length: hosted.view.editor.notes.text.utf16.count)
        spin(0.02)
        XCTAssertTrue(hosted.view.writeSelection(to: board, types: NotesPasteboard.written))
        XCTAssertEqual(board.string(forType: .string), "• one\n• two", "the plain words for others")
        XCTAssertNotNil(board.data(forType: .rtf))
        hosted.view.editor.insert(NotesText())
        hosted.view.editor.insert(try XCTUnwrap(NotesPasteboard.read(board)))
        spin(0.05)
        XCTAssertEqual(model.text, "- one\n- **two**")
        board.clearContents()
        board.setData(Data("<b>web</b>".utf8), forType: .html)
        XCTAssertNil(NotesPasteboard.read(board), "HTML is never read")
    }
    #else
    func testCopyAndPasteOnThePasteboard() throws {
        let (model, hosted) = try writing()
        defer { hosted.close() }
        UIPasteboard.general.string = "- one\n- **two**"
        hosted.view.paste(nil)
        spin(0.05)
        XCTAssertEqual(hosted.view.editor.notes.text, "•\tone\n•\ttwo", "Markdown is read")
        hosted.view.selectedRange = NSRange(location: 0, length: hosted.view.editor.notes.text.utf16.count)
        spin(0.02)
        hosted.view.cut(nil)
        XCTAssertEqual(UIPasteboard.general.string, "• one\n• two", "the plain words for others")
        XCTAssertNotNil(UIPasteboard.general.data(forPasteboardType: "public.rtf"))
        hosted.view.paste(nil)
        spin(0.05)
        XCTAssertEqual(model.text, "- one\n- **two**")
        UIPasteboard.general.string = "**as it is**"
        hosted.press(.enter)
        hosted.press(.enter)
        hosted.view.pasteAndMatchStyle(nil)
        spin(0.05)
        XCTAssertEqual(hosted.view.editor.notes.text, "•\tone\n•\ttwo\n**as it is**", "the letters alone")
        XCTAssertEqual(NotesText(markdown: model.text).text, hosted.view.editor.notes.text, "and they stay letters")
    }
    #endif

    /// A word cut takes one of its two spaces along, and pasted among others it brings one.
    func testSmartSpacing() throws {
        let (_, hosted) = try writing("one two three, four\n- five six")
        defer { hosted.close() }
        let editor = hosted.view.editor
        func cut(_ word: String) -> String {
            select(hosted, word)
            editor.cut()
            defer { editor.history.undoManager.undo() }
            return editor.notes.text
        }
        XCTAssertEqual(cut("two"), "one three, four\n•\tfive six")
        XCTAssertEqual(cut("one"), "two three, four\n•\tfive six")
        XCTAssertEqual(cut("three"), "one two, four\n•\tfive six")
        XCTAssertEqual(cut("four"), "one two three,\n•\tfive six")
        XCTAssertEqual(cut("five"), "one two three, four\n•\tsix")
        XCTAssertEqual(cut("wo"), "one t three, four\n•\tfive six", "part of a word is that part")
        XCTAssertTrue(editor.isWholeWords((editor.notes.text as NSString).range(of: "two three")))
        XCTAssertFalse(editor.isWholeWords((editor.notes.text as NSString).range(of: "two ")))
        func paste(at place: Int) -> String {
            hosted.view.selection = NSRange(location: place, length: 0)
            spin(0.01)
            editor.insert(editor.spaced(NotesText(markdown: "**new**")))
            defer { editor.history.undoManager.undo() }
            return editor.markdown.components(separatedBy: "\n")[0]
        }
        XCTAssertEqual(paste(at: 3), "one **new** two three, four")
        XCTAssertEqual(paste(at: 4), "one **new** two three, four")
        XCTAssertEqual(paste(at: 0), "**new** one two three, four")
        XCTAssertEqual(paste(at: 14), "one two three, **new** four")
    }

    /// Words dragged from one item to another, over numbers that change: every letter arrives, and it is one step to undo.
    func testWordsDraggedToAnotherPlace() throws {
        let stored = "above\n1. one *two*\n2. three\n3. four"
        let (model, hosted) = try writing(stored)
        defer { hosted.close() }
        let editor = hosted.view.editor
        func place(_ words: String) -> NSRange { (editor.notes.text as NSString).range(of: words) }
        editor.move(place("two"), to: NSMaxRange(place("four")), copies: false)
        XCTAssertEqual(editor.notes.text, "above\n1.\tone \n2.\tthree\n3.\tfourtwo")
        XCTAssertEqual(hosted.view.selection.location, editor.notes.text.utf16.count)
        editor.history.undoManager.undo()
        XCTAssertEqual(editor.markdown, stored)
        editor.move(place("four"), to: 0, copies: false)
        XCTAssertEqual(editor.notes.text, "fourabove\n1.\tone two\n2.\tthree\n3.\t")
        editor.history.undoManager.undo()
        // A whole item and its line's end, to before the first one.
        let three = place("three")
        editor.move(NSRange(location: three.location, length: place("four").location - three.location), to: place("one").location, copies: false)
        XCTAssertTrue(editor.notes.text.contains("three") && editor.notes.text.contains("one") && editor.notes.text.contains("four"), editor.notes.text)
        editor.history.undoManager.undo()
        editor.move(place("one"), to: place("three").location, copies: true)
        XCTAssertEqual(editor.notes.text, "above\n1.\tone two\n2.\tonethree\n3.\tfour")
        editor.move(place("above"), to: 2, copies: false)
        XCTAssertEqual(editor.notes.text, "above\n1.\tone two\n2.\tonethree\n3.\tfour", "onto itself: nothing")
        _ = model
    }

    // MARK: Links

    func testLinksOpenWhileTheTextIsNotBeingWrittenIn() throws {
        let model = Model()
        model.text = "See [the map](https://example.org/map) and https://example.org/x"
        let hosted = try host(model)
        defer { hosted.close() }
        let view = hosted.view, layout = view.editor.stack.layoutManager, container = view.editor.stack.container
        func middle(_ words: String) -> CGPoint {
            let glyphs = layout.glyphRange(forCharacterRange: (view.editor.notes.text as NSString).range(of: words), actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        func link(_ words: String, command: Bool = false) -> String? {
            #if os(macOS)
            view.link(under: middle(words), command: command)?.absoluteString
            #else
            view.link(under: middle(words))?.absoluteString
            #endif
        }
        XCTAssertEqual(link("the map"), "https://example.org/map")
        XCTAssertEqual(link("example.org/x"), "https://example.org/x")
        XCTAssertNil(link("See"))
        #if os(macOS)
        func click(_ words: String, _ flags: NSEvent.ModifierFlags = []) throws {
            let place = middle(words)
            view.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(NSPoint(x: place.x, y: place.y), to: nil),
                                                                  modifierFlags: flags, timestamp: 0, windowNumber: hosted.window.windowNumber,
                                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        try click("the map")
        XCTAssertEqual(model.opened.map(\.absoluteString), ["https://example.org/map"])
        XCTAssertFalse(hosted.hasKeyboard, "it opens and does nothing else")
        #else
        let action = try XCTUnwrap(view.accessibilityCustomActions?.first)
        XCTAssertEqual(action.name, "Open “the map”")
        XCTAssertTrue(action.actionHandler?(action) ?? false)
        XCTAssertEqual(model.opened.map(\.absoluteString), ["https://example.org/map"])
        #endif
        model.isFocused = true
        spin(2) { hosted.hasKeyboard }
        XCTAssertNil(link("the map"), "written in: the caret goes there")
        #if os(macOS)
        try click("example.org/x", .command)
        XCTAssertEqual(model.opened.last?.absoluteString, "https://example.org/x", "but for ⌘")
        #endif
    }

    func testAnAddressIsALinkAsItIsTyped() throws {
        let (model, hosted) = try writing()
        defer { hosted.close() }
        type(hosted, "at https://example.org/a now")
        spin(0.05)
        let place = (hosted.view.editor.notes.text as NSString).range(of: "https://example.org/a")
        XCTAssertEqual(hosted.view.editor.link(at: place.location), "https://example.org/a")
        XCTAssertEqual(hosted.view.editor.link(at: NSMaxRange(place) - 1), "https://example.org/a")
        XCTAssertNil(hosted.view.editor.link(at: NSMaxRange(place) + 1))
        XCTAssertEqual(model.text, "at https://example.org/a now")
        // Changed, it is the link it says; an address behind words, or behind another address, is left alone.
        hosted.view.selection = NSRange(location: NSMaxRange(place), length: 0)
        spin(0.02)
        type(hosted, "b")
        XCTAssertEqual(hosted.view.editor.link(at: place.location), "https://example.org/ab")
        model.text = "[https://short.example](https://example.org/long) x"
        spin(1) { hosted.view.editor.notes.text.hasSuffix(" x") }
        hosted.view.selection = NSRange(location: hosted.view.editor.notes.text.utf16.count, length: 0)
        type(hosted, "y")
        spin(0.05)
        XCTAssertEqual(model.text, "[https://short.example](https://example.org/long) xy")
    }

    func testWhatALinkMayOpen() {
        XCTAssertEqual(NotesLink.url("https://example.org/a b")?.absoluteString.hasPrefix("https://example.org/a"), true)
        XCTAssertEqual(NotesLink.url("example.org/a")?.absoluteString, "https://example.org/a")
        XCTAssertEqual(NotesLink.url("example.org:8080/a")?.absoluteString, "https://example.org:8080/a")
        XCTAssertEqual(NotesLink.url("mailto:a@example.org")?.absoluteString, "mailto:a@example.org")
        XCTAssertNil(NotesLink.url("file:///etc/hosts"))
        XCTAssertNil(NotesLink.url("javascript:alert(1)"))
        XCTAssertNil(NotesLink.url(" "))
    }

    // MARK: Size

    func testItGrowsToItsLinesAndThenScrolls() throws {
        let (model, hosted) = try writing("one")
        defer { hosted.close() }
        #if os(macOS)
        func height() -> CGFloat { hosted.view.enclosingScrollView!.frame.height }
        #else
        func height() -> CGFloat { hosted.view.frame.height }
        #endif
        let one = height()
        XCTAssertGreaterThan(one, 0)
        var heights = [one]
        for _ in 2...15 {
            hosted.press(.enter)
            type(hosted, "next")
            spin(0.05)
            heights.append(height())
        }
        let line = one + hosted.view.editor.look.lineSpacing
        for index in 1..<12 { XCTAssertEqual(heights[index] - heights[index - 1], line, accuracy: 1.5, "line \(index + 1)") }
        XCTAssertEqual(heights[12], heights[11], "twelve lines and no more")
        XCTAssertEqual(heights[14], heights[11])
        model.maxLines = 5
        spin(0.3)
        XCTAssertEqual(height(), heights[4], accuracy: 1)
        XCTAssertGreaterThan(contentHeight(hosted), height(), "the rest scrolls inside")
        model.maxLines = 40
        spin(0.3)
        XCTAssertEqual(contentHeight(hosted), height(), accuracy: 0.6, "and what is all in sight has nothing to scroll")
    }

    /// A stored description as its card opens: every line of it in sight, at any width.
    func testAnOpenedDescriptionIsAllInSight() throws {
        for text in ["one\ntwo", "- one\n- two\nthree", Self.everything, "a\n\nb", "- one\n",
                     "The plan for **Saturday**:\n- Tickets, printed, for all four of us and the two who come later\n- The cooler\n1. Meet\n2. <u>Be on time</u>\nMap: https://example.org/map"] {
            let model = Model()
            model.text = text
            let hosted = try host(model)
            defer { hosted.close() }
            spin(0.1)
            let layout = hosted.view.editor.stack.layoutManager
            let bottom = max(layout.usedRect(for: hosted.view.editor.stack.container).maxY, layout.extraLineFragmentRect.maxY)
            #if os(macOS)
            let height = hosted.view.enclosingScrollView!.frame.height
            #else
            let height = hosted.view.frame.height
            #endif
            XCTAssertEqual(height, bottom, accuracy: 1.5, text)
            XCTAssertEqual(contentHeight(hosted), height, accuracy: 1.5, text)
            model.isFocused = true
            spin(2) { hosted.hasKeyboard }
            type(hosted, "x")
            spin(0.05)
            XCTAssertEqual(hosted.view.editor.stack.storage.layoutManagers.count, 1, "laid out once from then on")
        }
    }

    private func contentHeight(_ hosted: Hosted) -> CGFloat {
        #if os(macOS)
        hosted.view.frame.height
        #else
        hosted.view.contentSize.height
        #endif
    }

    /// The keyboard coming and going moves nothing in the field. Its height to a pixel: this host stands in the middle of what the keyboard
    /// leaves, and SwiftUI cuts a frame to whole pixels by where it stands (on iOS 26 188 pt with the keyboard and 187.67 without it).
    func testNothingMovesWithTheKeyboard() throws {
        let model = Model()
        model.text = Self.everything
        let hosted = try host(model)
        defer { hosted.close() }
        let layout = hosted.view.editor.stack.layoutManager
        func lines() -> [CGRect] { (0..<layout.numberOfGlyphs).map { layout.lineFragmentUsedRect(forGlyphAt: $0, effectiveRange: nil) } }
        func check(_ when: String, line: UInt = #line) {
            let now = lines(), moved = zip(now, resting).enumerated().first { $1.0 != $1.1 }
            XCTAssertEqual(now.count, resting.count, "\(when): the letters", line: line)
            XCTAssertNil(moved, "\(when): the first letter that moved, and from where", line: line)
            XCTAssertEqual(hosted.view.frame.width, size.width, accuracy: 0.5, when, line: line)
            XCTAssertEqual(hosted.view.frame.height, size.height, accuracy: 0.5, when, line: line)
        }
        spin(0.2)
        let resting = lines(), size = hosted.view.frame.size
        XCTAssertFalse(model.formatter.isWriting)
        model.isFocused = true
        spin(2) { hosted.hasKeyboard && model.formatter.isWriting }
        spin(0.2)
        XCTAssertTrue(model.formatter.isWriting)
        check("with the keyboard")
        model.isFocused = false
        spin(2) { !hosted.hasKeyboard }
        spin(0.1)
        XCTAssertFalse(model.formatter.isWriting)
        check("without it again")
    }

    func testAReadOnlyDescriptionShowsItsWordsAndNoButtons() throws {
        let (model, hosted) = try { () -> (Model, Hosted) in
            let model = Model()
            model.text = "- **one**"
            model.isEditable = false
            return (model, try self.host(model))
        }()
        defer { hosted.close() }
        XCTAssertEqual(hosted.view.editor.notes.text, "•\tone")
        #if os(macOS)
        hosted.window.makeFirstResponder(hosted.view)
        #else
        hosted.view.becomeFirstResponder()
        #endif
        spin(0.1)
        XCTAssertFalse(model.formatter.isWriting)
        hosted.view.editor.press(.bold)
        XCTAssertEqual(model.text, "- **one**")
    }

    // MARK: Speed

    /// The work of one key in a long description, from the key to the owner told; printed for the record.
    func testAKeyInALongDescription() throws {
        for letters in [500, 5_000, 20_000] {
            let line = "- a line of a **long** description, with some words in it\n"
            let opened = ProcessInfo.processInfo.systemUptime
            let (model, hosted) = try writing(String(repeating: line, count: letters / line.count))
            print("NOTES opened \(letters): \(Int((ProcessInfo.processInfo.systemUptime - opened) * 1000)) ms with its window")
            defer { hosted.close() }
            hosted.view.selection = NSRange(location: hosted.view.editor.notes.text.utf16.count / 2, length: 0)
            spin(0.1)
            var times: [Double] = []
            for letter in "some words typed" {
                let start = ProcessInfo.processInfo.systemUptime
                hosted.type(String(letter))
                times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                spin(0.01)
            }
            let median = times.sorted()[times.count / 2]
            print("NOTES key at \(letters): median \(String(format: "%.2f", median)) ms, worst \(String(format: "%.2f", times.max() ?? 0)) ms")
            XCTAssertLessThan(median, 60, "at \(letters) letters")
            func took(_ body: () -> Void) -> String {
                let start = ProcessInfo.processInfo.systemUptime
                for _ in 0..<5 { body() }
                return String(format: "%.2f", (ProcessInfo.processInfo.systemUptime - start) * 200)
            }
            let editor = hosted.view.editor, notes = editor.notes, stored = model.text, caret = NSRange(location: notes.text.utf16.count / 2, length: 0)
            print("NOTES of it: read \(took { _ = editor.stack.read() }) write \(took { _ = notes.markdown(over: editor.original) })",
                  "restyle \(took { editor.stack.restyle(caret, look: editor.look) }) typed \(took { _ = NotesEditing.typed(" ", in: notes, selection: caret) })",
                  "same \(took { _ = notes == editor.stack.read() }) parts \(took { _ = TaskNotes.savedParts(stored) }) list \(took { _ = NotesEditing.list(at: caret, in: notes) })")
        }
    }
}
