import XCTest
import SwiftUI
import SwiftData
import Observation
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#else
import AppKit
#endif
import HITListCore
@testable import HITList

/// The review of brief 220 (2026-12-27): what a person can still do to it. Every test here failed on 49b39fd2 and on 3c4f284e;
/// the lines at fault and whether 0.9.23 did the same are said at each.
@MainActor
final class Review220Tests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()
    /// Saturday 31 October 2026, 2 pm, as `TaskPopoutTitleTests`.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 14))! }
    private func day(_ offset: Int, hour: Int? = nil) -> Date {
        let d = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        return hour.map { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: d)! } ?? d
    }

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

    /// The editor's title after `keys` are typed at `offset` of it, one change each, then taken back one by one.
    private func typing(_ keys: String, at offset: Int, thenTakenBack: Bool, in draft: inout TaskEditorDraft) {
        var at = offset
        for key in keys {
            var text = draft.title
            text.insert(key, at: text.index(text.startIndex, offsetBy: at))
            draft.title = text
            at += 1
        }
        guard thenTakenBack else { return }
        for _ in keys {
            var text = draft.title
            at -= 1
            text.remove(at: text.index(text.startIndex, offsetBy: at))
            draft.title = text
        }
    }

    // MARK: 6. A stored date that wakes

    /// The caret lands inside "Friday" (since brief 220 a tap puts it at the letter under the finger), a space goes in there
    /// by mistake and Backspace takes it out. The title reads as it did, and "Friday" is a date: it lights up, Confirm sets
    /// it and takes the word out of the title, though nothing was changed. `TaskEditorDraft.carried` cuts the stretch in two
    /// at the space and never joins it again. 0.9.23's `carried` did the same; its taps put the caret beside a word.
    func testAKeyTypedInsideAStoredDateAndTakenBackLeavesItAWord() throws {
        for (stored, keys, at) in [("Dinner Friday with Ana", " ", 12), ("Dinner Friday with Ana", "x", 10), ("Call mom tomorrow", "a", 15),
                                   ("Rent next friday", " big", 9), ("Clean the car every week", " ", 19)] {
            let (task, context) = task(stored)
            var draft = TaskEditorDraft(task: task)
            typing(keys, at: at, thenTakenBack: true, in: &draft)
            XCTAssertEqual(draft.title, stored)
            XCTAssertEqual(lit(draft, task), [], "“\(keys)” typed in “\(stored)” and taken back: nothing is new in it")
            try draft.commit(to: task, in: context, parser: parser())
            XCTAssertEqual(task.title, stored, "Confirm leaves the title")
            XCTAssertNil(task.dueDate, "and sets no date: \(stored)")
            XCTAssertNil(task.recurrence, stored)
        }
    }

    /// A comma put between the words of a stored date, or a second space: the words are the stored ones still. `isStored`
    /// asks for one unbroken stretch, and `core` drops punctuation only at the phrase's ends. The same in 0.9.23.
    func testACommaOrASpaceBetweenTheWordsOfAStoredDateDoesNotWakeIt() throws {
        for (stored, key, at) in [("Flight Jan 5 2027", ",", 12), ("Class tue thu", ",", 9), ("Gym every mon wed fri", ",", 13),
                                  ("Rent next friday", " ", 9), ("Call at 5 about it", " ", 7)] {
            let (task, context) = task(stored)
            var draft = TaskEditorDraft(task: task)
            typing(key, at: at, thenTakenBack: false, in: &draft)
            let edited = draft.title
            XCTAssertEqual(lit(draft, task), [], "“\(edited)”: only “\(key)” was typed")
            try draft.commit(to: task, in: context, parser: parser())
            XCTAssertEqual(task.title, TaskLimits.singleLine(edited), "Confirm leaves the title")
            XCTAssertNil(task.dueDate, edited)
            XCTAssertNil(task.recurrence, edited)
        }
    }

    // MARK: 6. A typed date taken for a stored one

    /// The whole title pasted over (Select All, Paste): "tomorrow" is in the new words as it was in the old, so it is taken
    /// for the stored one and only "at 5" is read: five today instead of tomorrow. New with `EditedWords`: 0.9.23 read it.
    func testATitlePastedOverTheOldOneIsReadWhole() throws {
        let (task, context) = task("Call mom tomorrow")
        var draft = TaskEditorDraft(task: task)
        draft.title = "Dentist tomorrow at 5"
        XCTAssertEqual(lit(draft, task), ["tomorrow", "at 5"])
        try draft.commit(to: task, in: context, parser: parser())
        XCTAssertEqual(task.dueDate, day(1, hour: 17), "tomorrow at five, not today")
        XCTAssertEqual(task.title, "Dentist")
    }

    /// Review Inbox compares the stored title with the finished one, not key by key. The field emptied and a new title typed
    /// with the old one's day in it: the card's chips say "Fri" and "P2", and Return sets the priority alone. New with
    /// `EditedWords`: 0.9.23 dated the task.
    func testADateTypedInReviewInboxIsRead() throws {
        let (task, context) = task("Party friday")
        let typed = "Buy cake friday p2"
        XCTAssertNotNil(parser().parse(typed).dueDate, "the chip the card shows while it is typed")
        let outcome = ReviewTitleEdit.apply(typed, parser: parser(), to: task, in: context)
        XCTAssertEqual(task.dueDate, day(6), "Friday 6 November")
        XCTAssertTrue(outcome.handled, "dated, so it leaves the review")
        XCTAssertEqual(task.title, "Buy cake")
    }

    /// A highlight kept as text with its comma ("friday,"), the comma deleted, then both undone: Undo's last step is the
    /// highlight's, and it does nothing, since the phrase is held without its comma by then
    /// (`QuickAddDisabledPhrase.carried` keeps `core`, `switchBackOn` looks for the phrase as it was).
    func testUndoBringsBackAHighlightWhoseCommaWentAndCameBack() throws {
        let text = "Dinner friday, with Ana"
        var draft = QuickAddDraft(context: .inbox, text: text)
        let token = try XCTUnwrap(draft.parsed(parser(), .final).tokens.first)
        XCTAssertEqual(token.text, "friday,")
        draft.disable(token)
        draft.text = "Dinner friday with Ana"
        XCTAssertEqual(draft.parsed(parser(), .final).tokens, [], "still kept as text without its comma")
        draft.text = text // Undo: the comma
        draft.switchBackOn(token) // Undo: the highlight
        XCTAssertEqual(draft.parsed(parser(), .final).tokens.map(\.text), ["friday,"], "the highlight is back")
    }

    // MARK: 1 and 5. A key typed before the field was drawn again

    private func spin(_ seconds: TimeInterval, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// The editor's title over a draft, as `TaskPopout` holds it.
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

    /// A word of the stored title deleted, then brought back with Undo: "Friday" is the stored one, and it lights up as if it
    /// had been typed. Undo is no typing (George: "Make sure that editing a task doesn't retrigger Quick Add dates that were
    /// already in the task text"). The same in 0.9.23.
    func testAStoredDateBroughtBackByUndoIsStillAWord() throws {
        let (task, _) = task("Dinner Friday")
        let owner = Owner(TaskEditorDraft(task: task))
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: Title(owner: owner))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        func find(in view: UIView) -> HighlightUITextView? {
            (view as? HighlightUITextView) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        var found: HighlightUITextView?
        spin(2) { found = find(in: window); return (found?.bounds.width ?? 0) > 0 }
        let title = try XCTUnwrap(found)
        title.becomeFirstResponder()
        spin(0.3)
        title.selectedRange = NSRange(location: 6, length: 7)
        title.deleteBackward()
        #else
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 380, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Title(owner: owner))
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close() }
        var found: HighlightNSTextView?
        spin(2) { found = window.contentView.flatMap(Self.title); return (found?.bounds.width ?? 0) > 0 }
        let title = try XCTUnwrap(found)
        window.makeFirstResponder(title)
        spin(0.3)
        title.setSelectedRange(NSRange(location: 6, length: 7))
        title.deleteBackward(nil)
        while (title.undoManager?.groupingLevel ?? 0) > 0 { title.undoManager?.endUndoGrouping() }
        #endif
        spin(0.3)
        XCTAssertEqual(owner.draft.title, "Dinner")
        title.undoManager?.undo()
        spin(0.3)
        XCTAssertEqual(owner.draft.title, "Dinner Friday")
        XCTAssertEqual(lit(owner.draft, task), [], "Undo typed nothing")
    }

    #if os(macOS)
    private static func title(in view: NSView) -> HighlightNSTextView? {
        (view as? HighlightNSTextView) ?? view.subviews.lazy.compactMap { title(in: $0) }.first
    }

    /// The Mac's quick-add card, which stays open for the next task: Return, and the next task's letters come while the first
    /// is being saved, so they wait in the event queue and reach the title before it was drawn empty. They land behind the
    /// task just added ("Buy milkeggs"), and that is what the next Return adds. `onSubmit` in
    /// `HighlightTextView+macOS.swift` empties the owner's text and leaves the view's for the next draw.
    func testTheNextTasksLettersTypedWhileTheFirstIsSavedAreItsOwn() throws {
        let suite = "Review220Tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = ModelContainerFactory.preview()
        self.container = container
        let popouts = PopoutController(draftDefaults: defaults)
        popouts.openQuickAdd(.inbox)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 560, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: QuickAddPopout(context: .inbox, onClose: {}).environment(popouts)
            .modelContainer(container).frame(width: 560, height: 400))
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close() }
        var found: HighlightNSTextView?
        spin(3) { found = window.contentView.flatMap(Self.title); return (found?.bounds.width ?? 0) > 0 }
        let title = try XCTUnwrap(found)
        window.makeFirstResponder(title)
        spin(0.7)

        let codes: [Character: UInt16] = ["\r": 36, "e": 14, "g": 5, "s": 1]
        func send(_ words: String) {
            for key in words {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, characters: String(key),
                                             charactersIgnoringModifiers: String(key), isARepeat: false, keyCode: codes[key] ?? 0)!
                NSApp.postEvent(event, atStart: false)
            }
            // The app's own loop, the keys given to the title: a test's window is never key.
            let end = Date().addingTimeInterval(0.6)
            while Date() < end {
                guard let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true)
                else { continue }
                if event.type == .keyDown { title.keyDown(with: event) } else { NSApp.sendEvent(event) }
            }
        }
        for key in "Buy milk" {
            title.insertText(String(key), replacementRange: NSRange(location: NSNotFound, length: 0))
            spin(0.02)
        }
        spin(0.2)
        send("\reggs")
        XCTAssertEqual(title.string, "eggs", "the next task's own letters")
        send("\r")
        let titles = try container.mainContext.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted()
        XCTAssertEqual(titles, ["Buy milk", "eggs"])
    }
    #endif

    #if os(iOS)
    // MARK: 3. A tap's turn that comes late

    /// Two quick taps on a word, the first one's turn coming late: UIKit has selected the word by then, and `CaretTaps.settle`
    /// puts a caret in its place. The second tap is not received (`tapCount > 1`), so nothing calls the first one's turn off.
    /// Here the order is set by hand; under a finger it is `Review220UITests.testTwoTapsRightAfterTypingSelectTheWord`.
    func testAWordSelectedByASecondTapStaysSelected() throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        let text = UITextView(frame: CGRect(x: 20, y: 120, width: 320, height: 60))
        text.text = "alpha beta gamma delta"
        window.rootViewController?.view.addSubview(text)
        text.becomeFirstResponder()
        spin(0.4)
        text.selectedRange = NSRange(location: 22, length: 0)
        CaretTaps.shared.install(on: window)
        let tap = try XCTUnwrap((window.gestureRecognizers ?? []).compactMap { $0 as? CaretTaps.Tap }.first)
        let inBeta = try XCTUnwrap(text.position(from: text.beginningOfDocument, offset: 8))
        let letter = text.caretRect(for: inBeta)
        let point = CGPoint(x: letter.midX, y: letter.midY)
        // The first tap, as the recognizer hands it over.
        XCTAssertTrue(CaretTaps.shared.gestureRecognizer(tap, shouldReceive: Finger(on: text, at: point, tap: 1)))
        XCTAssertEqual(tap.before, CaretTaps.before(text))
        tap.state = .ended
        CaretTaps.shared.perform(NSSelectorFromString("tapped:"), with: tap)
        // UIKit's double tap, before the main queue's next turn: the second finger comes down, then the word is selected.
        XCTAssertFalse(CaretTaps.shared.gestureRecognizer(tap, shouldReceive: Finger(on: text, at: point, tap: 2)),
                       "the second tap is UIKit's")
        text.selectedRange = NSRange(location: 6, length: 4)
        spin(0.2)
        XCTAssertEqual(text.selectedRange, NSRange(location: 6, length: 4), "“beta” is still selected")
    }

    /// One tap alone still puts the caret under the finger, however late its turn comes.
    func testATapAlonePutsTheCaretUnderTheFinger() throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        let text = UITextView(frame: CGRect(x: 20, y: 120, width: 320, height: 60))
        text.text = "alpha beta gamma delta"
        window.rootViewController?.view.addSubview(text)
        text.becomeFirstResponder()
        spin(0.4)
        text.selectedRange = NSRange(location: 22, length: 0)
        CaretTaps.shared.install(on: window)
        let tap = try XCTUnwrap((window.gestureRecognizers ?? []).compactMap { $0 as? CaretTaps.Tap }.first)
        let letter = text.caretRect(for: try XCTUnwrap(text.position(from: text.beginningOfDocument, offset: 8)))
        XCTAssertTrue(CaretTaps.shared.gestureRecognizer(tap, shouldReceive: Finger(on: text, at: CGPoint(x: letter.midX, y: letter.midY), tap: 1)))
        tap.state = .ended
        CaretTaps.shared.perform(NSSelectorFromString("tapped:"), with: tap)
        text.selectedRange = NSRange(location: 6, length: 4)
        spin(0.2)
        XCTAssertEqual(text.selectedRange, NSRange(location: 8, length: 0), "UIKit took the word; the finger was inside it")
    }

    /// A finger coming down on `text`, the `tap`th in a row.
    private final class Finger: UITouch {
        private let text: UITextView, point: CGPoint, tap: Int
        init(on text: UITextView, at point: CGPoint, tap: Int) {
            self.text = text
            self.point = point
            self.tap = tap
        }
        override var tapCount: Int { tap }
        override var type: UITouch.TouchType { .direct }
        override var view: UIView? { text }
        override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    struct Checklist: View {
        let task: TaskItem
        @State var draft: TaskEditorDraft
        var body: some View { ScrollView { SubtaskChecklist(task: task, draft: $draft).padding() } }
    }

    /// "Add Sub-task" on the iPhone: Return, and the next letters come while the first sub-task is being saved, before the
    /// field was drawn empty. They land behind the one just added: "SocksCharger". `textFieldShouldReturn` empties the
    /// owner's text and leaves the field's for the next draw (`SubtaskLineField.swift`).
    func testTheNextSubtasksLettersTypedWhileTheFirstIsSavedAreItsOwn() throws {
        let (task, _) = task("Pack")
        var draft = TaskEditorDraft(task: task)
        draft.startAddingSubtask()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: Checklist(task: task, draft: draft).environment(PopoutController())
            .modelContainer(container!))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        func find(in view: UIView) -> UITextField? {
            (view as? UITextField) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        var found: UITextField?
        spin(3) { found = find(in: window); return found != nil }
        let field = try XCTUnwrap(found)
        field.becomeFirstResponder()
        spin(0.3)
        func type(_ words: String) { for key in words { field.insertText(String(key)) } }
        type("Socks")
        spin(0.1)
        _ = field.delegate?.textFieldShouldReturn?(field)
        type("Ch")
        spin(0.3)
        type("arger")
        spin(0.1)
        _ = field.delegate?.textFieldShouldReturn?(field)
        spin(0.3)
        XCTAssertEqual(task.orderedSubtasks.map(\.title), ["Socks", "Charger"])
    }
    #endif
}
