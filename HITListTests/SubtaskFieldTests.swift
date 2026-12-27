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

/// The one-line field of a sub-task (`SubtaskLineField`: the editor's "Add Sub-task", quick add's lines): it keeps every key,
/// as the title does (`TextAgreement`), and the editor keeps it in sight as sub-tasks are added above it. Both from a picture
/// of the review of brief 220 (2026-12-27): "Socks" typed at speed was added as "Soc", and the fourth sub-task was typed
/// under the keyboard.
@MainActor
final class SubtaskFieldTests: XCTestCase {
    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    @Observable
    final class Model {
        var line = ""
        var unrelated = 0
        var added: [String] = []
        func add() {
            added.append(line)
            line = ""
        }
    }

    struct Host: View {
        @Bindable var model: Model
        var body: some View {
            VStack {
                SubtaskLineField(placeholder: "Sub-task \(model.unrelated)", text: $model.line, isFocused: true,
                                 onReturn: { model.add() }, onDeleteEmpty: {})
                Text("\(model.unrelated)")
            }
            .frame(width: 320)
        }
    }

    #if os(iOS)
    private func window(_ root: some View, height: CGFloat? = nil) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        if let height { window.frame.size.height = height }
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        return window
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private static func all<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) }
    }

    private func words(_ field: UITextField) -> String { field.text ?? "" }
    private func type(_ field: UITextField, _ words: String) { for key in words { field.insertText(String(key)) } }
    /// Letters in the field that its owner has not been told of.
    private func putWithoutTelling(_ field: UITextField, _ words: String) { field.text = (field.text ?? "") + words }
    private func pressReturn(_ field: UITextField) { _ = field.delegate?.textFieldShouldReturn?(field) }

    private func field(_ window: UIWindow) throws -> UITextField {
        var found: UITextField?
        spin(3) { found = Self.all(UITextField.self, in: window).first; return found?.isFirstResponder == true }
        return try XCTUnwrap(found)
    }
    #else
    private func window(_ root: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func close(_ window: NSWindow) { window.contentView = nil; window.orderOut(nil); window.close() }

    private static func field(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    private func editor(_ field: NSTextField) -> NSTextView? { field.currentEditor() as? NSTextView }
    private func words(_ field: NSTextField) -> String { editor(field)?.string ?? field.stringValue }
    private func type(_ field: NSTextField, _ words: String) {
        for key in words { editor(field)?.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }
    private func putWithoutTelling(_ field: NSTextField, _ words: String) {
        guard let editor = editor(field), let storage = editor.textStorage else { return }
        storage.append(NSAttributedString(string: words, attributes: editor.typingAttributes))
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
    }
    private func pressReturn(_ field: NSTextField) {
        guard let editor = editor(field) else { return }
        _ = (field.delegate as? NSTextFieldDelegate)?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:)))
    }

    private func field(_ window: NSWindow) throws -> NSTextField {
        var found: NSTextField?
        spin(3) { found = window.contentView.flatMap(Self.field); return found?.currentEditor() != nil }
        return try XCTUnwrap(found)
    }
    #endif

    // MARK: No key is lost

    /// Keys in the field that its owner has not heard of yet, and an update for some other reason: they stay, and reach it.
    func testAnUpdateThatLandsBeforeTheOwnerHeardTakesNoKeyAway() throws {
        let model = Model()
        let window = window(Host(model: model))
        defer { close(window) }
        let field = try field(window)
        type(field, "Soc")
        spin(0.2)
        putWithoutTelling(field, "ks")
        model.unrelated += 1
        spin(2) { model.line == "Socks" }
        XCTAssertEqual(words(field), "Socks", "the keys stay in the field")
        XCTAssertEqual(model.line, "Socks", "and reach its owner")
    }

    /// Return pressed before the owner heard of the last keys: they are the line's, all of them.
    func testReturnTakesTheWholeLine() throws {
        let model = Model()
        let window = window(Host(model: model))
        defer { close(window) }
        let field = try field(window)
        type(field, "Soc")
        spin(0.2)
        putWithoutTelling(field, "ks")
        pressReturn(field)
        spin(0.2)
        XCTAssertEqual(model.added, ["Socks"])
        XCTAssertEqual(words(field), "", "empty for the next one")
        type(field, "Charger")
        spin(0.1)
        pressReturn(field)
        spin(0.2)
        XCTAssertEqual(model.added, ["Socks", "Charger"])
    }

    /// As fast as a machine types, the owner drawing for its own reasons in between.
    func testNoKeyIsLostHoweverFastTheyCome() throws {
        let model = Model()
        let window = window(Host(model: model))
        defer { close(window) }
        let field = try field(window)
        for (i, line) in ["Socks", "Charger", "Passport", "Book", "Umbrella"].enumerated() {
            for (j, key) in line.enumerated() {
                type(field, String(key))
                withAnimation(.easeOut(duration: 0.12)) { model.unrelated += 1 }
                if (i + j) % 3 == 0 { spin(0.001) }
            }
            pressReturn(field)
        }
        spin(0.3)
        XCTAssertEqual(model.added, ["Socks", "Charger", "Passport", "Book", "Umbrella"])
    }

    #if os(macOS)
    // MARK: The Mac's editor

    /// "Add Sub-task" in the Mac's editor, the keys coming as an event queue hands them over: Return, then the next one's letters
    /// at once. Each sub-task has its own, all of them.
    func testTheEditorsFieldKeepsEveryKeyAcrossReturn() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        let task = TaskItem(title: "Pack")
        context.insert(task)
        try context.save()
        var typed = TaskEditorDraft(task: task)
        typed.startAddingSubtask()
        typed.newSubtask = "Toothbrush"
        let carry = EditorCarryOver()
        carry.keep(typed, showsNotes: false, for: task)
        let window = window(TaskPopout(task: task, carryOver: carry).environment(PopoutController()).modelContainer(container)
            .frame(width: 560, height: 600))
        window.setContentSize(NSSize(width: 560, height: 600))
        defer { close(window) }
        func fields(in view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap { fields(in: $0) }
        }
        var found: NSTextField?
        spin(3) { found = window.contentView.flatMap { fields(in: $0).first { $0.stringValue == "Toothbrush" } }; return found != nil }
        window.makeFirstResponder(try XCTUnwrap(found))
        spin(0.3)
        func send(_ words: String) {
            for key in words {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, characters: String(key),
                                             charactersIgnoringModifiers: String(key), isARepeat: false, keyCode: key == "\r" ? 36 : 0)!
                NSApp.postEvent(event, atStart: false)
            }
            // The app's own loop, the keys given to whatever has the cursor: a test's window is never key.
            let end = Date().addingTimeInterval(0.8)
            while Date() < end {
                guard let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true)
                else { continue }
                if event.type == .keyDown { window.firstResponder?.keyDown(with: event) } else { NSApp.sendEvent(event) }
            }
        }
        send("\rsocks\rcharger\rpassport\r")
        XCTAssertEqual(task.orderedSubtasks.map(\.title), ["Toothbrush", "socks", "charger", "passport"])
    }
    #endif

    #if os(iOS)
    // MARK: In sight

    /// The whole editor, no taller than what a phone's keyboard leaves of it. Six sub-tasks added one after another: the field
    /// for the next is within the scrolling middle each time.
    func testTheFieldStaysInSightAsSubtasksAreAdded() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        let task = TaskItem(title: "Pack")
        context.insert(task)
        try context.save()
        // The editor opened with its field in use, as after a fold on the Duo.
        var typed = TaskEditorDraft(task: task)
        typed.startAddingSubtask()
        typed.newSubtask = "Toothbrush"
        let carry = EditorCarryOver()
        carry.keep(typed, showsNotes: false, for: task)
        let window = window(TaskPopout(task: task, carryOver: carry).environment(PopoutController()).modelContainer(container), height: 460)
        defer { close(window) }
        var found: UITextField?
        spin(3) { found = Self.all(UITextField.self, in: window).first; return found != nil }
        let field = try XCTUnwrap(found)
        field.becomeFirstResponder()
        spin(0.5)
        let names = ["Toothbrush", "Socks", "Charger", "Passport", "Book", "Umbrella", "Keys"]
        for name in names {
            if name != names[0] { type(field, name) }
            spin(0.05)
            pressReturn(field)
            spin(0.6)
            let scroll = try XCTUnwrap(sequence(first: field as UIView, next: \.superview).first { $0 is UIScrollView } as? UIScrollView)
            let seen = scroll.convert(scroll.bounds, to: window), at = field.convert(field.bounds, to: window)
            XCTAssertTrue(at.minY >= seen.minY - 1 && at.maxY <= seen.maxY + 1,
                          "after “\(name)”: the field is at \(Int(at.minY))–\(Int(at.maxY)), what shows is \(Int(seen.minY))–\(Int(seen.maxY))")
        }
        XCTAssertEqual(task.orderedSubtasks.map(\.title), names)
    }
    #endif
}
