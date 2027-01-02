import XCTest
import SwiftUI
import HITListCore
@testable import HITList

/// Anything at all pressed in a description's own text view, in any order (review 247): letters, Return, Backspace, levels, styles, lists, pastes,
/// corrections, letters that are composed and taken back. After each the card holds what stands there and opens again as it is, no letter
/// is gone that nobody took, and Undo and Redo bring back every state.
@MainActor
final class NotesAnythingTests: XCTestCase {
    #if os(macOS)
    private typealias Field = NotesNSTextView
    #else
    private typealias Field = NotesUITextView
    #endif

    /// The same every run.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let starts = [
        "- one\n- two\n- three", "1. **Flights**\n\n   - Window seat\n   - Aisle\n2. **Hotel**\n   words under it", "Plain words here", "1. one\n1. two\n1. three",
        "Run:\n```\nmake all\n- x\n```\nDone", "a\r\nb\r\n- c\r\n- d\r\n", "**bold _both_** plain <u>under</u> ~~gone~~ `code`", "* a\n  * b\n  * c\n* d",
        "See https://a.example/x_y and [words](https://b.example) too", "\\- no item\n2026\\. A year\n\\*stars\\*", "- a\n\n\n- b\n\nwords\n- c", "",
    ]

    private func rest(_ seconds: TimeInterval) {
        #if os(macOS)
        EventLoop.wait(seconds)
        #else
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
        #endif
    }

    /// How many letters the words have: a list's markers are none.
    private func letters(_ text: String) -> Int {
        text.split(whereSeparator: \.isNewline).reduce(0) { sum, line in
            var words = line.drop { $0 == "\t" }
            if let tab = words.firstIndex(of: "\t") {
                let marker = words[..<tab]
                let isNumber = marker.count > 1 && marker.last == "." && marker.dropLast().allSatisfy { $0.isASCII && $0.isNumber }
                if marker == "•" || isNumber { words = words[words.index(after: tab)...] }
            }
            return sum + words.unicodeScalars.filter { !$0.properties.isWhitespace }.count
        }
    }

    #if os(macOS)
    /// What is typed here is the test's, whatever the person at this Mac has macOS write for them (`MadeUpMouse.swift`).
    func testNobodysOwnReplacementsComeIn() throws {
        let (field, close) = try open(NotesFieldTests.Model())
        defer { close() }
        XCTAssertFalse(field.isAutomaticTextReplacementEnabled)
        XCTAssertFalse(field.isAutomaticSpellingCorrectionEnabled)
        XCTAssertFalse(field.isAutomaticQuoteSubstitutionEnabled)
        XCTAssertFalse(field.isAutomaticDashSubstitutionEnabled)
    }
    #endif

    func testAnythingAtAll() throws {
        for seed in 0..<TestDepth.of(5, whole: 72) {
            let start = Self.starts[seed % Self.starts.count], model = NotesFieldTests.Model()
            model.text = start
            let (field, close) = try open(model)
            defer { close() }
            press(60, in: field, model, start, Dice(state: UInt64(seed) &* 7919 &+ 5))
        }
    }

    private func press(_ keys: Int, in field: Field, _ model: NotesFieldTests.Model, _ start: String, _ dice: Dice) {
        var dice = dice, log: [String] = []
        let editor = field.editor, undo = editor.history.undoManager, first = editor.notes
        func check(_ holds: Bool, _ what: @autoclosure () -> String) {
            if !holds { XCTFail("\(what()), after \(log.suffix(6)) in \(start.debugDescription): \(editor.notes.text.debugDescription)") }
        }
        for _ in 0..<keys {
            let before = editor.notes.text as NSString, caret = field.selection
            func place() -> Int { before.rangeOfComposedCharacterSequences(for: NSRange(location: Int.random(in: 0...before.length, using: &dice), length: 0)).location }
            let count = letters(before as String)
            let without = before.replacingCharacters(in: caret, with: String(before.substring(with: caret).filter(\.isNewline)))
            /// The letters there must be, where it is plain.
            var expected: Int?
            switch Int.random(in: 0..<20, using: &dice) {
            case 0...4:
                let letter = ["a", "b", " ", "x", "é", "\u{1F600}", "-", "1"].randomElement(using: &dice)!
                log.append("\(letter.debugDescription) at \(caret)")
                field.type(letter)
                if letter != " " { expected = letters(without) + 1 }
            case 5, 6: log.append("Return at \(caret)"); field.enter(); expected = letters(without)
            case 7, 8: log.append("Backspace at \(caret)"); field.rub()
            case 9: log.append("in"); editor.press(.indent); expected = count
            case 10: log.append("out"); editor.press(.outdent); expected = count
            case 11, 12:
                let a = place(), b = Bool.random(using: &dice) ? a : place()
                log.append("select \(min(a, b)), \(abs(a - b))")
                field.selection = NSRange(location: min(a, b), length: abs(a - b))
                expected = count
            case 13:
                let key = [NotesKey.bold, .italic, .underline, .strikethrough, .bullets, .numbers].randomElement(using: &dice)!
                log.append("\(key) at \(caret)")
                editor.press(key)
                if key != .bullets, key != .numbers { expected = count }
            case 14:
                let words = ["word", "- p\n- q", "one\ntwo", "**b**", "1. n\n2. m\n", "a\n\nb"].randomElement(using: &dice)!
                log.append("paste \(words.debugDescription) at \(caret)")
                editor.insert(NotesText(markdown: words))
                expected = letters(without) + letters(NotesText(markdown: words).text)
            case 15, 16:
                for word in ["に", "にほ", "にほん"].prefix(Int.random(in: 1...3, using: &dice)) { field.compose(word) }
                switch Int.random(in: 0..<3, using: &dice) {
                case 0: log.append("composed at \(caret)"); field.type("日本"); expected = letters(without) + 2
                case 1: log.append("composed and left at \(caret)"); field.unmarkText()
                default: log.append("composed and given up at \(caret)"); field.compose(""); expected = letters(without)
                }
            case 17:
                let last = NSRange(location: max(0, caret.location - 3), length: 3), gone = caret.location < 3 ? "\n" : before.substring(with: last)
                guard caret.length == 0, !gone.contains(where: { $0.isNewline || $0 == "\t" }), before.rangeOfComposedCharacterSequences(for: last) == last
                else { continue }
                log.append("\(gone.debugDescription) corrected")
                field.put("eggs", over: last)
                expected = count - letters(gone) + 4
            case 18:
                guard undo.canUndo else { continue }
                log.append("undone and redone")
                let now = editor.notes
                undo.undo()
                let then = editor.notes
                undo.redo()
                check(editor.notes == now, "redone it is another")
                undo.undo()
                check(editor.notes == then, "undone again it is another")
                if Bool.random(using: &dice) { undo.redo() }
            default: log.append("drawn"); model.unrelated += 1; rest(0.01)
            }
            rest(0.002)
            let words = editor.notes.text
            check(words == field.shown, "the editor does not know what stands there: \(field.shown.debugDescription)")
            if let expected { check(letters(words) == expected, "\(letters(words)) letters and not \(expected)") }
            check(model.text == editor.markdown, "the card holds \(model.text.debugDescription)")
            check(letters(NotesText(markdown: model.text).text) == letters(words), "opened again it is another")
        }
        while undo.canRedo { undo.redo() }
        let last = editor.notes
        while undo.canUndo { undo.undo() }
        rest(0.01)
        check(editor.notes == first && model.text == start, "all of it undone is not the start: \(model.text.debugDescription)")
        while undo.canRedo { undo.redo() }
        check(editor.notes == last, "all of it redone is not the end")
    }

    /// The field in a window, with the keyboard.
    private func open(_ model: NotesFieldTests.Model) throws -> (Field, () -> Void) {
        var found: Field?
        #if os(macOS)
        func first(in view: NSView) -> Field? { (view as? Field) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NotesFieldTests.Host(model: model))
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<300 where (found?.bounds.width ?? 0) == 0 { rest(0.01); found = window.contentView.flatMap(first) }
        func hasKeyboard() -> Bool { window.firstResponder === found }
        let close = { window.contentView = nil; window.orderOut(nil); window.close() }
        #else
        func first(in view: UIView) -> Field? { (view as? Field) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: NotesFieldTests.Host(model: model))
        window.makeKeyAndVisible()
        for _ in 0..<300 where (found?.bounds.width ?? 0) == 0 { rest(0.01); found = first(in: window) }
        func hasKeyboard() -> Bool { found?.isFirstResponder == true }
        let close = { window.isHidden = true; window.rootViewController = nil }
        #endif
        let field = try XCTUnwrap(found)
        model.isFocused = true
        for _ in 0..<300 where !hasKeyboard() { rest(0.01) }
        return (field, close)
    }
}

#if os(macOS)
private extension NotesNSTextView {
    var shown: String { string }
    func type(_ letters: String) { insertText(letters, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    func enter() { doCommand(by: #selector(insertNewline(_:))) }
    func rub() { doCommand(by: #selector(deleteBackward(_:))) }
    func put(_ word: String, over range: NSRange) { insertText(word, replacementRange: range) }
    func compose(_ word: String) {
        setMarkedText(word, selectedRange: NSRange(location: word.utf16.count, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }
}
#else
private extension NotesUITextView {
    var shown: String { textStorage.string }
    func type(_ letters: String) { insertText(letters) }
    func enter() { insertText("\n") }
    func rub() { deleteBackward() }
    func compose(_ word: String) { setMarkedText(word, selectedRange: NSRange(location: word.utf16.count, length: 0)) }
    func put(_ word: String, over range: NSRange) {
        let start = position(from: beginningOfDocument, offset: range.location)!, end = position(from: start, offset: range.length)!
        replace(textRange(from: start, to: end)!, withText: word)
    }
}
#endif
