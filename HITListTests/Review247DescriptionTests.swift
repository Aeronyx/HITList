import XCTest
import SwiftUI
import SwiftData
import SQLite3
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import HITListCore
@testable import HITList

/// Review 247a (round 45): a description's words in the cards they are written in, when a card goes, the app is left or a save fails.
@MainActor
final class Review247DescriptionTests: XCTestCase {
    #if os(macOS)
    private typealias Field = NotesNSTextView
    private typealias Window = NSWindow
    #else
    private typealias Field = NotesUITextView
    private typealias Window = UIWindow
    #endif

    // MARK: A window with the cards in it

    @MainActor
    @Observable
    final class Stage {
        var phase = ScenePhase.active
    }

    /// The cards as `PopoutHost` shows them: there while the controller says so.
    struct Cards: View {
        let popouts: PopoutController
        let stage: Stage

        var body: some View {
            ZStack {
                if let task = popouts.task { TaskPopout(task: task).id(task.id) }
                if let ref = popouts.state.sharedTask { SharedTaskPopout(ref: ref).id(ref.taskID) }
            }
            .frame(width: 380, height: 640)
            .environment(popouts)
            .environment(\.scenePhase, stage.phase)
        }
    }

    private var windows: [Window] = []
    private var containers: [ModelContainer] = []
    private let stage = Stage()

    override func tearDown() async throws {
        for window in windows {
            #if os(macOS)
            window.contentView = nil
            window.orderOut(nil)
            window.close()
            #else
            window.isHidden = true
            window.rootViewController = nil
            #endif
        }
        windows = []
        containers = []
    }

    private func spin(_ seconds: TimeInterval = 0.05, until done: () -> Bool = { false }) {
        #if os(macOS)
        for _ in 0..<max(1, Int(seconds / 0.01)) where !done() { EventLoop.wait(0.01) }
        #else
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        #endif
    }

    private func store() throws -> ModelContext {
        let container = ModelContainerFactory.preview()
        for task in try container.mainContext.fetch(FetchDescriptor<TaskItem>()) { container.mainContext.delete(task) }
        try container.mainContext.save()
        containers.append(container)
        return container.mainContext
    }

    private func task(_ title: String, _ notes: String, in context: ModelContext) throws -> TaskItem {
        let task = TaskItem(title: title, notes: notes)
        context.insert(task)
        try context.save()
        return task
    }

    private func show(_ popouts: PopoutController, _ context: ModelContext) -> Window {
        let root = Cards(popouts: popouts, stage: stage).modelContainer(context.container).preferredColorScheme(.dark)
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        #else
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        #endif
        windows.append(window)
        return window
    }

    private func field(in window: Window) throws -> Field {
        #if os(macOS)
        func first(in view: NSView) -> Field? { (view as? Field) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }
        var found: Field?
        spin(3) { found = window.contentView.flatMap(first); return (found?.bounds.width ?? 0) > 0 }
        #else
        func first(in view: UIView) -> Field? { (view as? Field) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }
        var found: Field?
        spin(3) { found = first(in: window); return (found?.bounds.width ?? 0) > 0 }
        #endif
        return try XCTUnwrap(found, "the description")
    }

    /// Words at the end of the description, as the keyboard puts them there.
    private func type(_ words: String, into field: Field) {
        #if os(macOS)
        field.window?.makeFirstResponder(field)
        spin(0.05)
        for letter in words {
            if letter == "\n" { field.insertNewline(nil) } else {
                field.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        #else
        field.becomeFirstResponder()
        spin(0.05)
        for letter in words { field.insertText(String(letter)) }
        #endif
        spin(0.05)
    }

    // MARK: Letters that are being composed

    private func compose(_ words: String, caret: Int, in field: Field) {
        #if os(macOS)
        field.setMarkedText(words, selectedRange: NSRange(location: caret, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #else
        field.setMarkedText(words, selectedRange: NSRange(location: caret, length: 0))
        #endif
        spin(0.05)
    }

    private func opened(_ notes: String) throws -> (task: TaskItem, popouts: PopoutController, window: Window, field: Field) {
        let context = try store()
        let task = try task("Pack for the trip", notes, in: context)
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!)
        popouts.open(task)
        let window = show(popouts, context)
        return (task, popouts, window, try field(in: window))
    }

    /// Japanese, or an accent on its way: ⌘Return with the letters still underlined saves them as they stand. On the Mac nobody had told the card.
    func testLettersBeingComposedAreSavedAsTheyStand() throws {
        let (task, popouts, _, field) = try opened("Bring")
        type(" ", into: field)
        compose("にほん", caret: 3, in: field)
        field.coordinator?.parent.onSubmit()
        spin(2) { !popouts.state.isTaskOpen }
        XCTAssertEqual(task.notes, "Bring にほん")
    }

    /// The keyboard goes elsewhere in the middle of it: the letters are the description's, and the next one stands after them.
    func testLettersBeingComposedStayWhenTheKeyboardGoes() throws {
        let (_, _, _, field) = try opened("Bring")
        type(" ", into: field)
        compose("にほん", caret: 3, in: field)
        #if os(macOS)
        field.window?.makeFirstResponder(nil)
        #else
        field.resignFirstResponder()
        #endif
        spin(0.2)
        XCTAssertFalse(field.isComposing)
        type("x", into: field)
        XCTAssertEqual(field.editor.notes.text, "Bring にほんx")
        XCTAssertEqual(field.coordinator?.parent.text, "Bring にほんx")
    }

    /// A word the keyboard offers, in gray after the caret, is nobody's yet: Confirm saves what was typed.
    func testAWordOnlyOfferedIsNotSaved() throws {
        let (task, popouts, _, field) = try opened("Bring")
        type(" two tow", into: field)
        compose("els", caret: 0, in: field)
        XCTAssertEqual(field.coordinator?.parent.text, "Bring two tow")
        field.coordinator?.parent.onSubmit()
        spin(2) { !popouts.state.isTaskOpen }
        XCTAssertEqual(task.notes, "Bring two tow")
    }

    /// And it is in nobody's way: Return goes on with the list, and the buttons do what they say. They did nothing while a word was offered.
    func testAWordOnlyOfferedIsInNobodysWay() throws {
        let (_, _, _, field) = try opened("- buy")
        type(" mil", into: field)
        compose("k", caret: 0, in: field)
        #if os(macOS)
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #else
        field.insertText("\n")
        #endif
        spin(0.05)
        XCTAssertEqual(field.editor.notes.text, "•\tbuy mil\n•\t")
        type("tow", into: field)
        for (key, then) in [(NotesKey.bold, "- buy mil\n- tow"), (.numbers, "- buy mil\n1. tow"), (.indent, "- buy mil\n    1. tow"),
                            (.outdent, "- buy mil\n1. tow"), (.numbers, "- buy mil\ntow")] {
            compose("els", caret: 0, in: field)
            field.editor.press(key)
            spin(0.02)
            XCTAssertEqual(field.editor.markdown, then, key.rawValue)
            XCTAssertEqual(field.coordinator?.parent.text, then, key.rawValue)
        }
        compose("els", caret: 0, in: field)
        field.editor.insert(NotesText(text: "els"))
        XCTAssertEqual(field.editor.markdown, "- buy mil\ntowels", "a paste too")
        // Return outside a list is a line.
        compose("k", caret: 0, in: field)
        #if os(macOS)
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #else
        field.insertText("\n")
        #endif
        spin(0.05)
        XCTAssertEqual(field.editor.notes.text, "•\tbuy mil\ntowels\n")
        XCTAssertEqual(field.selection, NSRange(location: (field.editor.notes.text as NSString).length, length: 0))
        while field.editor.history.undoManager.canUndo { field.editor.history.undoManager.undo() }
        XCTAssertEqual(field.editor.markdown, "- buy")
    }

    /// Composed and given up, or offered and not taken: the caret is heard again. A button changed the line it had been in before.
    func testAfterAComposingThatWentTheButtonsActWhereTheCaretIs() throws {
        let (_, _, _, field) = try opened("- one\n- two")
        type("", into: field)
        for (words, caret) in [("abc", 0), ("に", 1)] {
            compose(words, caret: caret, in: field)
            compose("", caret: 0, in: field)
            XCTAssertEqual(field.coordinator?.parent.text, "- one\n- two", "and none of it is kept: \(words)")
            field.selection = NSRange(location: 3, length: 0)
            spin(0.05)
            field.editor.press(.numbers)
            spin(0.05)
            XCTAssertEqual(field.editor.markdown, "1. one\n- two", words)
            field.editor.history.undoManager.undo()
            field.selection = NSRange(location: (field.editor.notes.text as NSString).length, length: 0)
            spin(0.05)
        }
    }

    // MARK: The card is taken away

    /// ⌘N, a reminder that is tapped, another list: the card goes without a question, and what was typed in it went too. It lands, as it
    /// does when the app is left.
    func testWhatWasTypedLandsWhenTheCardIsTakenAway() throws {
        let context = try store()
        let other = try task("Call the desk", "", in: context)
        let ways: [(String, (PopoutController) -> Void)] = [
            ("New Task", { $0.openQuickAdd(.inbox) }), ("another task", { $0.open(other) }), ("another list", { $0.closeAll() }),
        ]
        for (what, away) in ways {
            let task = try task("Pack for the trip", "Bring", in: context)
            let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!)
            popouts.open(task)
            let window = show(popouts, context)
            type(" two towels", into: try field(in: window))
            XCTAssertEqual(task.notes, "Bring", "typing waits for Confirm")
            away(popouts)
            spin(2) { task.notes != "Bring" }
            XCTAssertEqual(task.notes, "Bring two towels", what)
            popouts.closeAll()
        }
    }

    /// ⌘N once more, or "Add task" somewhere else, over a new task that is begun: its card was emptied.
    func testNewTaskKeepsTheCardThatIsBegun() {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!)
        popouts.openQuickAdd(.inbox)
        let empty = popouts.state.quickAdd?.id
        popouts.openQuickAdd(.today, placement: .inline("list"))
        XCTAssertNotEqual(popouts.state.quickAdd?.id, empty, "nothing in it: the other one opens")
        let begun = popouts.state.quickAdd
        popouts.nextTask(isBegun: true)
        popouts.openQuickAdd()
        XCTAssertEqual(popouts.state.quickAdd, begun)
        // Added, or put away with Discard: the next card opens.
        popouts.nextTask(isBegun: false)
        popouts.openQuickAdd()
        XCTAssertNotEqual(popouts.state.quickAdd?.id, begun?.id)
        popouts.nextTask(isBegun: true)
        popouts.beginClosingQuickAdd()
        let going = popouts.state.quickAdd?.id
        popouts.openQuickAdd()
        XCTAssertNotEqual(popouts.state.quickAdd?.id, going)
        popouts.closeAll()
    }

    /// Discard and Confirm mean what they did.
    #if os(macOS)
    func testDiscardStillDropsIt() throws {
        let context = try store()
        let task = try task("Pack for the trip", "Bring", in: context)
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!)
        popouts.open(task)
        let window = show(popouts, context)
        let field = try field(in: window)
        type(" two towels", into: field)
        for _ in 0..<2 {
            field.cancelOperation(nil)
            spin(0.5) { !popouts.state.isTaskOpen }
        }
        XCTAssertFalse(popouts.state.isTaskOpen, "Esc asked, Esc again discarded")
        spin(0.6)
        XCTAssertEqual(task.notes, "Bring")
    }
    #endif

    /// The task is deleted on another device while its card is written in: the card goes and writes nothing. Of two copies of a task one goes
    /// (`Deduplicator`): what was typed lands in the one that stays.
    func testACardWhoseTaskIsDeleted() throws {
        for hasCopy in [false, true] {
            let context = try store()
            let task = try task("Pack for the trip", "Bring", in: context)
            let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!)
            popouts.open(task)
            let window = show(popouts, context)
            type(" two towels", into: try field(in: window))
            if hasCopy {
                let copy = TaskItem(title: task.title, notes: task.notes)
                copy.id = task.id
                context.insert(copy)
            }
            context.delete(task)
            XCTAssertTrue(popouts.closeTaskIfDeleted(in: context))
            try context.save()
            spin(1)
            XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.notes), hasCopy ? ["Bring two towels"] : [])
        }
    }

    // MARK: A shared task

    private func sharedRow(_ notes: String) throws -> (SharedRows, SharedTasksStore, SharedTaskRef) {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Shared Tasks")
        let task = try store.addTask(to: list.id, title: "Book the cabin", notes: notes)
        return (SharedRows(store: { store }), store, SharedTaskRef(taskID: task.id, listID: list.id))
    }

    /// iOS may end the app while it is in the background, and typing in a shared task's card went with it; a task of one's own is saved then.
    func testASharedDescriptionLandsWhenTheAppIsLeft() throws {
        let context = try store()
        let (rows, _, ref) = try sharedRow("Two nights")
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!, sharedRows: rows)
        popouts.openShared(ref)
        let window = show(popouts, context)
        let field = try field(in: window)
        type(" near the lake\n- ", into: field)
        XCTAssertEqual(rows.row(ref.taskID)?.task.notes.value, "Two nights")
        stage.phase = .background
        spin(1) { rows.row(ref.taskID)?.task.notes.value != "Two nights" }
        XCTAssertEqual(rows.row(ref.taskID)?.task.notes.value, "Two nights near the lake")
        stage.phase = .active
        spin(0.2)
        XCTAssertEqual(field.editor.notes.text, "Two nights near the lake\n•\t", "and the card is as it was left")
        XCTAssertTrue(popouts.state.isSharedTaskOpen)
    }

    func testASharedDescriptionLandsWhenTheCardIsTakenAway() throws {
        let context = try store()
        let (rows, _, ref) = try sharedRow("Two nights")
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!, sharedRows: rows)
        popouts.openShared(ref)
        let window = show(popouts, context)
        type(" near the lake", into: try field(in: window))
        popouts.closeAll()
        spin(2) { rows.row(ref.taskID)?.task.notes.value != "Two nights" }
        XCTAssertEqual(rows.row(ref.taskID)?.task.notes.value, "Two nights near the lake")
    }

    /// Another member gives the task a new name while its card is open here and only the description is typed in: the name went back.
    func testAnotherMembersTitleStands() throws {
        let (rows, store, ref) = try sharedRow("Two nights")
        var draft = SharedTaskDraft(task: try XCTUnwrap(rows.row(ref.taskID)).task)
        try store.setTitle("Book the big cabin", task: ref.taskID, in: ref.listID)
        XCTAssertFalse(draft.hasPendingChanges(for: try XCTUnwrap(rows.row(ref.taskID)).task), "nothing typed, nothing to ask about")
        draft.notes = "Three nights"
        XCTAssertTrue(try draft.commit(to: XCTUnwrap(rows.row(ref.taskID)), in: rows))
        XCTAssertEqual(rows.row(ref.taskID)?.task.title.value, "Book the big cabin")
        XCTAssertEqual(rows.row(ref.taskID)?.task.notes.value, "Three nights")
        // And one that is typed is saved, the space after it still in its field when the app was only left.
        draft.title = "Book it by Friday "
        try draft.commitOnLeaving(to: XCTUnwrap(rows.row(ref.taskID)), in: rows)
        XCTAssertEqual(rows.row(ref.taskID)?.task.title.value, "Book it by Friday")
        XCTAssertEqual(draft.title, "Book it by Friday ")
        XCTAssertFalse(draft.hasPendingChanges(for: try XCTUnwrap(rows.row(ref.taskID)).task))
    }

    /// A task moved to Shared Tasks takes its sub-tasks along as a list in the description, which is read as Markdown since 1.0.3: "__init__"
    /// had lost its underscores there. And a list that is set in kept its first line only at the margin, with the others under it.
    func testSubtasksInASharedDescriptionKeepTheirLetters() throws {
        let context = try store()
        let (rows, _, _) = try sharedRow("")
        let task = try task("Mend it", "  - a\n  - b", in: context)
        for (order, title) in ["Look at __init__ and *this*", "- 1. <b>x</b>", "Plain, 5*3"].enumerated() {
            let step = TaskItem(title: title)
            context.insert(step)
            (step.parent, step.sortOrder) = (task, order)
        }
        try context.save()
        let shared = try TaskActions.sharedCopy(of: task, rows: rows)
        XCTAssertEqual(NotesText(markdown: shared.task.notes.value).text,
                       "•\ta\n•\tb\n\n•\tLook at __init__ and *this*\n•\t- 1. <b>x</b>\n•\tPlain, 5*3")
    }

    // MARK: Two write in it at once

    /// The card is open on the Mac and written in; meanwhile the phone changes a line, or Claude adds one. Confirm wrote the card's text over it.
    func testWhatAnotherDeviceWroteStandsBesideWhatWasTyped() throws {
        let context = try store()
        let task = try task("Pack for the trip", "- towels\n- tent", in: context)
        var draft = TaskEditorDraft(task: task)
        draft.notes = "- towels\n- tent\n- lamp"
        task.notes = "- two towels\n- tent"
        XCTAssertTrue(try draft.commit(to: task, in: context))
        XCTAssertEqual(task.notes, "- two towels\n- tent\n- lamp")
        // Left and come back to: the card goes on from what is stored, and what it is confirmed with takes none of it away.
        draft.notes = "- two towels\n- tent\n- lamp\n- rope"
        task.notes = "- two towels\n- tent\n- lamp\n- matches"
        XCTAssertTrue(try draft.commitOnLeaving(to: task, in: context))
        XCTAssertEqual(task.notes, "- two towels\n- tent\n- lamp\n- rope\n- matches")
        XCTAssertEqual(draft.notes, task.notes)
        XCTAssertFalse(draft.hasPendingChanges(for: task))
        XCTAssertFalse(try draft.commit(to: task, in: context))
        XCTAssertEqual(task.notes, "- two towels\n- tent\n- lamp\n- rope\n- matches")
    }

    func testWhatAnotherMemberWroteStandsBesideWhatWasTyped() throws {
        let (rows, store, ref) = try sharedRow("Two nights")
        func row() throws -> SharedRow { try XCTUnwrap(rows.row(ref.taskID)) }
        var draft = SharedTaskDraft(task: try row().task)
        draft.notes = "Two nights\nnear the lake"
        try store.setNotes("Two nights\nwith a stove", task: ref.taskID, in: ref.listID)
        try draft.commitOnLeaving(to: row(), in: rows)
        XCTAssertEqual(try row().task.notes.value, "Two nights\nnear the lake\nwith a stove")
        draft.notes += "\nby Friday"
        XCTAssertTrue(try draft.commit(to: row(), in: rows))
        XCTAssertEqual(try row().task.notes.value, "Two nights\nnear the lake\nwith a stove\nby Friday")
    }

    // MARK: The app is left and come back to

    /// Claude and Todoist end a description with a line break. Each time the app was left with the card open the field got it once more,
    /// and the next words typed stood under blank lines nobody made.
    func testLeavingTheAppAddsNoLines() throws {
        let context = try store()
        for stored in ["Call the desk\n", "  - set in\n  - twice\n\n", "\nafter a blank line", "- one\n- "] {
            let task = try task("Pack for the trip", stored, in: context)
            var draft = TaskEditorDraft(task: task)
            for _ in 0..<3 { XCTAssertFalse(try draft.commitOnLeaving(to: task, in: context)) }
            XCTAssertEqual(draft.notes, stored)
            XCTAssertEqual(task.notes, stored)
        }
        // What was typed stands in the field as it was typed, and is stored without what is empty at its end.
        let task = try task("Pack for the trip", "Bring\n", in: context)
        var draft = TaskEditorDraft(task: task)
        draft.notes = "\n  Bring towels\n- "
        for _ in 0..<3 { try draft.commitOnLeaving(to: task, in: context) }
        XCTAssertEqual(task.notes, "Bring towels")
        XCTAssertEqual(draft.notes, "\n  Bring towels\n- ")
        // A description another device changed meanwhile is that one's, whole.
        draft = TaskEditorDraft(task: task)
        draft.title += " today"
        task.notes = "from the other device\n"
        try draft.commitOnLeaving(to: task, in: context)
        XCTAssertEqual(draft.notes, "from the other device\n")
    }

    // MARK: Paste

    /// A styled list whose items have tabs in them ("Milk", a tab, "2", a tab, "bottles"), as a table made a list or Word gives it. macOS reads
    /// the bullet as no letter any more, and the first words were taken for it and thrown away.
    func testAStyledListKeepsTheWordsBeforeItsTabs() {
        let list = NSMutableParagraphStyle()
        list.textLists = [NSTextList(markerFormat: .disc, options: 0)]
        let bold = HighlightPlatformFont(name: "Helvetica-Bold", size: 12)!
        func pasted(_ text: String) -> String { NotesPasteboard.notes(NSAttributedString(string: text, attributes: [.paragraphStyle: list, .font: bold])).text }
        XCTAssertEqual(pasted("Milk\t2\tbottles\nTea"), "•\tMilk\t2\tbottles\n•\tTea")
        XCTAssertEqual(pasted("12\tEggs\tlarge"), "•\t12\tEggs\tlarge")
        // The marker, where it does stand there, with a tab before it and without.
        XCTAssertEqual(pasted("\t•\tMilk\t2\tbottles\n\t•\tTea"), "•\tMilk\t2\tbottles\n•\tTea")
        XCTAssertEqual(pasted("•\tMilk\t2\tbottles\n•\tTea"), "•\tMilk\t2\tbottles\n•\tTea")
        XCTAssertEqual(pasted("\t3.\tMilk\t2\tbottles\n4)\tTea\n\tb.\tJam"), "3.\tMilk\t2\tbottles\n4.\tTea\n•\tJam")
    }

    // MARK: A save that fails

    private func sql(_ file: URL, _ words: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, words, nil, nil, nil), SQLITE_OK, words)
    }

    /// The store refuses the write, as a full disk does.
    func testAConfirmThatCannotBeSavedKeepsTheCardAndItsWords() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Review247-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "HITList.store")
        let container = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        containers.append(container)
        let context = container.mainContext
        let task = try task("Pack for the trip", "Bring", in: context)
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "Review247")!)
        popouts.open(task)
        let window = show(popouts, context)
        let field = try field(in: window)
        type(" two towels", into: field)
        sql(file, "create trigger no before update on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;")
        field.coordinator?.parent.onSubmit()
        spin(0.5)
        XCTAssertTrue(popouts.state.isTaskOpen, "the card stays")
        XCTAssertEqual(field.editor.notes.text, "Bring two towels")
        sql(file, "drop trigger no;")
        field.coordinator?.parent.onSubmit()
        spin(2) { !popouts.state.isTaskOpen }
        XCTAssertFalse(popouts.state.isTaskOpen)
        let anew = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        XCTAssertEqual(try anew.mainContext.fetch(FetchDescriptor<TaskItem>()).map(\.notes), ["Bring two towels"])
    }
}
