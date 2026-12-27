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

/// The second reading of brief 220 (2026-12-27), on 93384e99 and 9a04ac25: every test here fails there. What a stored title's words
/// may not do is light up when nobody typed them; what a sub-task's name may not do is come back over a newer one.
@MainActor
final class Review220SecondTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// Saturday 31 October 2026, 2 pm, as `TaskPopoutTitleTests`.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 14))! }

    private var container: ModelContainer?

    private func task(_ title: String) -> (TaskItem, ModelContext) {
        let container = ModelContainerFactory.preview()
        self.container = container
        let task = TaskItem(title: title)
        container.mainContext.insert(task)
        try? container.mainContext.save()
        return (task, container.mainContext)
    }

    private func parser() -> QuickAddParser {
        QuickAddParser(now: now, calendar: calendar, knownProjects: ["Work"], knownLabels: ["errands"])
    }

    private func lit(_ draft: TaskEditorDraft, _ task: TaskItem) -> [String] {
        draft.parsed(parser(), for: task, .final).tokens.filter { !$0.isSuperseded }.map(\.text)
    }

    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    // MARK: The title over a draft, in its own text view

    @Observable
    final class Owner {
        var draft: TaskEditorDraft
        var focused = false
        init(_ draft: TaskEditorDraft) { self.draft = draft }
    }

    struct Title: View {
        @Bindable var owner: Owner
        var body: some View {
            TokenHighlightField(placeholder: "Task name", text: $owner.draft.title, tokens: [], priority: .p4,
                                focus: $owner.focused, bordered: false, onSubmit: {}).frame(width: 320)
        }
    }

    #if os(iOS)
    @MainActor
    private struct Field {
        let window: UIWindow, view: HighlightUITextView
        var text: String { view.text }
        func select(_ location: Int, _ length: Int) { view.selectedRange = NSRange(location: location, length: length) }
        func type(_ key: String) { view.insertText(key) }
        func back() { view.deleteBackward() }
        /// `edit` as a step of its own in the undo history.
        func step(_ edit: () -> Void) { edit() }
        var undo: UndoManager? { view.undoManager }
        func close() { window.isHidden = true; window.rootViewController = nil }
    }

    private func open(_ owner: Owner) throws -> Field {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: Title(owner: owner))
        window.makeKeyAndVisible()
        func find(in view: UIView) -> HighlightUITextView? {
            (view as? HighlightUITextView) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        var found: HighlightUITextView?
        spin(2) { found = find(in: window); return (found?.bounds.width ?? 0) > 0 }
        let view = try XCTUnwrap(found)
        view.becomeFirstResponder()
        spin(0.3)
        return Field(window: window, view: view)
    }
    #else
    @MainActor
    private struct Field {
        let window: NSWindow, view: HighlightNSTextView
        var text: String { view.string }
        func select(_ location: Int, _ length: Int) { view.setSelectedRange(NSRange(location: location, length: length)) }
        func type(_ key: String) { view.insertText(key, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        func back() { view.deleteBackward(nil) }
        /// `edit` as a step of its own in the undo history, as a click in the text before the next one makes it. (A test has no
        /// events, whose ends close the history's groups.)
        func step(_ edit: () -> Void) {
            undo?.beginUndoGrouping()
            edit()
            view.breakUndoCoalescing()
            while (undo?.groupingLevel ?? 0) > 0 { undo?.endUndoGrouping() }
        }
        var undo: UndoManager? { view.undoManager }
        func close() { window.contentView = nil; window.orderOut(nil); window.close() }
    }

    static func title(in view: NSView) -> HighlightNSTextView? {
        (view as? HighlightNSTextView) ?? view.subviews.lazy.compactMap { title(in: $0) }.first
    }

    private func open(_ owner: Owner) throws -> Field {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Title(owner: owner))
        window.makeKeyAndOrderFront(nil)
        var found: HighlightNSTextView?
        spin(2) { found = window.contentView.flatMap(Self.title); return (found?.bounds.width ?? 0) > 0 }
        let view = try XCTUnwrap(found)
        window.makeFirstResponder(view)
        spin(0.3)
        return Field(window: window, view: view)
    }
    #endif

    /// Undo until the title reads `text`, or with no `text` until there is nothing more to undo; the titles on the way.
    @discardableResult
    private func undo(_ field: Field, to text: String? = nil, _ owner: Owner) -> [String] {
        var seen: [String] = []
        for _ in 0..<60 where text == nil || owner.draft.title != text {
            guard field.undo?.canUndo == true else { break }
            field.undo?.undo()
            spin(0.03)
            seen.append(owner.draft.title)
        }
        spin(0.1)
        return seen
    }

    /// The day deleted, typed again (a date now, as it should be), then thought better of: Undo all the way back. The title is
    /// the stored one, its "Friday" the stored word.
    func testUndoAllTheWayBackPastADayTypedAgain() throws {
        let (task, context) = task("Dinner Friday")
        let owner = Owner(TaskEditorDraft(task: task))
        let field = try open(owner)
        defer { field.close() }
        field.step {
            field.select(6, 7)
            field.back()
        }
        spin(0.1)
        XCTAssertEqual(owner.draft.title, "Dinner")
        field.step { for key in " Friday" { field.type(String(key)); spin(0.02) } }
        spin(0.1)
        XCTAssertEqual(lit(owner.draft, task), ["Friday"], "typed: a date")
        undo(field, owner)
        XCTAssertEqual(owner.draft.title, "Dinner Friday", "as it was stored")
        XCTAssertEqual(lit(owner.draft, task), [], "Undo has taken back everything typed")
        try owner.draft.commit(to: task, in: context, parser: parser())
        XCTAssertEqual(task.title, "Dinner Friday")
        XCTAssertNil(task.dueDate)
    }

    /// The day deleted, the app left (what was typed lands, the editor stays open), then Undo: the stored day is back.
    func testUndoAfterLeavingTheAppBringsBackAWord() throws {
        let (task, context) = task("Dinner Friday")
        let owner = Owner(TaskEditorDraft(task: task))
        let field = try open(owner)
        defer { field.close() }
        field.step {
            field.select(6, 7)
            field.back()
        }
        spin(0.1)
        try owner.draft.commitOnLeaving(to: task, in: context, parser: parser())
        spin(0.2)
        XCTAssertEqual(task.title, "Dinner")
        undo(field, to: "Dinner Friday", owner)
        XCTAssertEqual(owner.draft.title, "Dinner Friday")
        XCTAssertEqual(lit(owner.draft, task), [], "Undo typed nothing")
    }

    /// "withana" typed after a stored day on the iPhone's own keys, then a space: the keyboard parts the two words, capitalizes the
    /// name and the day before it, all in one change ("Lunch friday withana" → "Lunch Friday with Ana ", seen on the simulator,
    /// iOS 27.2, the date row then reading Friday). Every letter is the one that was there. `EditedWords.unchanged` now wants half
    /// of the words after the change to have stood before it, and two of these three are new to it.
    func testAKeyboardThatPartsTwoWordsDoesNotWakeTheDayBeforeThem() throws {
        for (stored, typed, mended) in [("Lunch friday", " withana", "Lunch Friday with Ana "),
                                        ("Call mom tomorrow", " aboutthe", "Call Mom Tomorrow about the "),
                                        ("Dinner next friday", " inthecity", "Dinner next Friday in the city ")] {
            let (task, context) = task(stored)
            var draft = TaskEditorDraft(task: task)
            for key in typed { draft.title.append(key) }
            XCTAssertEqual(lit(draft, task), [], draft.title)
            draft.title = mended
            XCTAssertEqual(lit(draft, task), [], "“\(mended)”: the keyboard's capitals and spaces")
            try draft.commit(to: task, in: context, parser: parser())
            XCTAssertNil(task.dueDate, mended)
        }
    }

    /// A slip inside a stored day, taken back, and then the words after it, at which the keyboard gives the day its capital. The slip
    /// left the day in two stretches side by side, and `carried` keeps a word through the keyboard's change only if one stretch
    /// holds all of it.
    func testTheKeyboardsCapitalAfterASlipTakenBackDoesNotWakeADay() throws {
        let (task, context) = task("Dinner friday")
        var draft = TaskEditorDraft(task: task)
        for text in ["Dinner fri day", "Dinner friday"] { draft.title = text }
        for key in " with" { draft.title.append(key) }
        XCTAssertEqual(lit(draft, task), [])
        draft.title = "Dinner Friday with " // the keyboard's, as the space is typed
        XCTAssertEqual(lit(draft, task), [])
        try draft.commit(to: task, in: context, parser: parser())
        XCTAssertEqual(task.title, "Dinner Friday with")
        XCTAssertNil(task.dueDate)
    }

    /// A highlight kept as text (a tap), its word deleted by mistake, and Undo. The history's next step back is the tap's, so
    /// the word is still the text it was when it went.
    func testUndoBringsBackAWordThatWasKeptAsText() throws {
        let (task, context) = task("Dinner")
        let owner = Owner(TaskEditorDraft(task: task))
        let field = try open(owner)
        defer { field.close() }
        field.step {
            field.select(6, 0)
            for key in " friday with Ana" { field.type(String(key)); spin(0.01) }
        }
        spin(0.1)
        let token = try XCTUnwrap(owner.draft.parsed(parser(), for: task, .final).tokens.first)
        XCTAssertEqual(token.text, "friday")
        owner.draft.disable(token) // the tap on its highlight
        spin(0.1)
        XCTAssertEqual(lit(owner.draft, task), [])
        field.step {
            field.select(6, 7)
            field.back()
        }
        spin(0.1)
        XCTAssertEqual(owner.draft.title, "Dinner with Ana")
        undo(field, to: "Dinner friday with Ana", owner)
        XCTAssertEqual(owner.draft.title, "Dinner friday with Ana")
        XCTAssertEqual(lit(owner.draft, task), [], "kept as text when it was deleted, kept as text when it is back")
        try owner.draft.commit(to: task, in: context, parser: parser())
        XCTAssertNil(task.dueDate)
    }

    /// A stop typed inside a stored date ("Jan 5" made "Jan. 5"), as a comma is.
    func testAStopInsideAStoredDateDoesNotWakeIt() throws {
        for (stored, edited) in [("Flight Jan 5", "Flight Jan. 5"), ("Call at 5 pm", "Call at 5. pm"), ("Rent in 3 days", "Rent in 3; days")] {
            let (task, context) = task(stored)
            var draft = TaskEditorDraft(task: task)
            draft.title = edited
            XCTAssertEqual(lit(draft, task), [], edited)
            try draft.commit(to: task, in: context, parser: parser())
            XCTAssertEqual(task.title, edited)
            XCTAssertNil(task.dueDate, edited)
        }
    }

    // MARK: A sub-task's name

    /// A tap on a sub-task's name and nothing typed; meanwhile the name it was given on another device arrives. Leaving the
    /// field, or Confirm, must not put the old name back over it: nobody typed it (as the title and the description since round
    /// 28). `Rename` holds only the text, not what it was opened with, so `titleToSave` takes any difference for typing.
    func testANameNobodyTypedInIsNotWrittenOverAnotherDevices() throws {
        let (task, context) = task("Pack")
        try TaskActions.addSubtask("Socks", to: task, in: context)
        let socks = try XCTUnwrap(task.orderedSubtasks.first)
        var draft = TaskEditorDraft(task: task)
        draft.beginRenaming(socks)
        socks.title = "Wool socks"
        try context.save()
        XCTAssertFalse(draft.hasPendingChanges(for: task), "nothing typed: × closes without asking")
        var confirmed = draft
        try confirmed.commit(to: task, in: context, parser: parser())
        XCTAssertEqual(socks.title, "Wool socks", "Confirm")
        socks.title = "Wool socks"
        draft.finishRenaming(in: context)
        XCTAssertEqual(socks.title, "Wool socks", "the field left")
    }

    /// The same in the quarter second in which the field left behind stays (`SubtaskChecklist.beginRenaming`: the name lands, then
    /// `land()` lands it again): what arrived in between stands.
    func testTheFieldLeftBehindDoesNotUndoANameThatArrived() throws {
        let (task, context) = task("Pack")
        try TaskActions.addSubtask("Socks", to: task, in: context)
        let socks = try XCTUnwrap(task.orderedSubtasks.first)
        var draft = TaskEditorDraft(task: task)
        draft.beginRenaming(socks)
        let leaving = try XCTUnwrap(draft.renaming) // a tap on another sub-task's name
        draft.finishRenaming(in: context)
        socks.title = "Wool socks" // another device's
        try context.save()
        TaskEditorDraft.land(leaving, in: context) // 250 ms later
        XCTAssertEqual(socks.title, "Wool socks")
    }

    // MARK: "#Inbox"

    /// "#Inbox" with the stop or the comma that ends its clause (two spaces make the stop on an iPhone): the Inbox, and no Group
    /// called "Inbox.".
    func testTheInboxWithAStopOrACommaAfterItIsTheInbox() throws {
        for typed in ["Buy milk #Inbox. ", "Buy milk #Inbox, p1", "Buy milk #inbox."] {
            let context = task("Something else").1
            let result = QuickAddDraft(context: .plain, text: typed).result(QuickAddParser(knownProjects: []))
            let made = try TaskActions.create(from: result, defaultProject: nil, defaultLabel: nil, in: context)
            XCTAssertNil(made.project, typed)
            XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), [], typed)
        }
    }
}
