import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList
#if os(macOS)
import AppKit
#endif

/// Nobody sets the pointer by hand but the one that keeps it (`HITPointer.swift`): read from the sources, wherever a test host may read them
/// (the iPhone's; the Mac's is sandboxed).
final class PointerSourcesTests: XCTestCase {
    func testOnlyTheKeeperSetsThePointer() throws {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("HITList")
        var files: [String: String] = [:]
        guard let walker = FileManager.default.enumerator(at: checkout, includingPropertiesForKeys: nil) else { throw XCTSkip("no sources here") }
        for case let url as URL in walker where url.pathExtension == "swift" { files[url.lastPathComponent] = try? String(contentsOf: url, encoding: .utf8) }
        guard files.count > 50 else { throw XCTSkip("this test host can't read the sources (\(files.count) files)") }
        func code(_ text: String) -> String { text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n") }
        let setters = files.filter { code($0.value).contains(/NSCursor[^\n]*\.(set|push|pop|hide)\(\)|addCursorRect/) }
        XCTAssertEqual(setters.keys.sorted(), ["HITPointer.swift"], "PointerKeeper.look() instead")
        let texts = files.filter { code($0.value).contains(".horizontalText") }
        XCTAssertEqual(texts.keys.sorted(), ["HITPointer.swift"], "textPointer() instead")
    }
}

#if os(macOS)
/// The pointer is what stands under the mouse now (round 45, brief 244; George: "Sometimes my mouse cursor is an I-beam when it should be an
/// arrow and won't revert"). The mouse is a made-up one (`MadeUpMouse`), which tells the text views of itself as AppKit does; what the system's
/// own fields do by their cursor rects a test does for them.
@MainActor
final class PointerTests: XCTestCase {
    private var stage: MacListStage?
    private var window: NSWindow!
    private static var kept: [ModelContainer] = []

    override func tearDown() async throws {
        MadeUpMouse.leave()
        stage?.close()
        if stage == nil {
            window?.contentViewController = nil
            window?.orderOut(nil)
            window?.close()
        }
        (stage, window) = (nil, nil)
        NSCursor.arrow.set()
    }

    private func spin(_ seconds: TimeInterval = 0.05) { EventLoop.wait(seconds) }
    private func wait(until isThere: () -> Bool) { for _ in 0..<60 where !isThere() { spin() } }
    private var root: NSView { window.contentView!.superview! }

    private func views<T: NSView>(_ type: T.Type, in view: NSView? = nil) -> [T] {
        let view = view ?? root
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    private func name(_ cursor: NSCursor) -> String {
        switch cursor {
        case .arrow: "arrow"
        case .iBeam: "I-beam"
        case .pointingHand: "hand"
        case .resizeLeftRight: "resize"
        default: "another"
        }
    }
    private var pointer: String { name(.current) }

    /// The middle of a view, in its window.
    private func middle(_ view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }

    /// The mouse on the middle of `view`, once a click there would reach it: a window or a card may still be on its way to its place.
    private func hover(_ view: NSView) {
        for _ in 0..<60 {
            let place = middle(view), root = view.window?.contentView?.superview
            if let window = view.window { MadeUpMouse.move(in: window, to: place) }
            if let root, reaches(view, at: place, in: root) { return }
            spin()
        }
    }

    /// A click at `place` comes to `view`. Before macOS 27 a hit test may end above it, at SwiftUI's own view whose box takes the click.
    private func reaches(_ view: NSView, at place: NSPoint, in root: NSView) -> Bool {
        guard let hit = root.hitTest(place) else { return false }
        if hit.isDescendant(of: view) { return true }
        if #unavailable(macOS 27) { return view.isDescendant(of: hit) }
        return false
    }

    private func openTheApp() throws {
        let stage = try MacListStage(tasks: 3) // the list's own card at their foot is in sight
        self.stage = stage
        window = stage.window
    }

    /// Over the list, the sidebar, the toolbar and the list again, none of which has a word to say about the pointer.
    private func checkTheRestOfTheWindow(_ when: String, line: UInt = #line) {
        for (what, place) in [("the list", NSPoint(x: 700, y: 60)), ("the sidebar", NSPoint(x: 100, y: 300)), ("the toolbar", NSPoint(x: 600, y: 620)), ("the list", NSPoint(x: 640, y: 90))] {
            MadeUpMouse.move(in: window, to: place)
            spin(0.02)
            XCTAssertEqual(pointer, "arrow", "\(when), over \(what)", line: line)
        }
    }

    // MARK: George's case

    /// Quick add, the editor and a list's own card, closed by Return, by Esc and by themselves with the mouse on their title or their
    /// description: an arrow at once, though the mouse rests, and wherever it goes from there. (Up to 1.0.3 the I-beam stayed up until the mouse
    /// came upon something with a pointer of its own.)
    func testTheIBeamGoesWithTheCardUnderTheMouse() throws {
        try openTheApp()
        let stage = try XCTUnwrap(stage), popouts = try XCTUnwrap(stage.popouts)
        let task = try XCTUnwrap(stage.context.fetch(FetchDescriptor<TaskItem>()).first)
        task.notes = "Two lines\nof a description"
        let quickAdd = { popouts.openQuickAdd(.inbox) }, editor = { popouts.open(task) }, inline = { popouts.openQuickAdd(.today, placement: .inline("list")) }
        let esc = { stage.pressEscape() }, enter = { _ = try? stage.pressReturn() }, itself = { popouts.closeAll() }
        let cases: [(String, String, () -> Void, () -> Void, String)] = [
            ("quick add", "Esc", quickAdd, esc, "title"), ("quick add", "itself", quickAdd, itself, "title"),
            ("the editor", "Esc", editor, esc, "title"), ("the editor", "Esc", editor, esc, "description"),
            ("the editor", "Return", editor, enter, "title"), ("the editor", "Return", editor, enter, "description"),
            ("a list's card", "Esc", inline, esc, "title"), ("a list's card", "itself", inline, itself, "title"),
        ]
        for (card, way, open, close, text) in cases {
            open()
            var view: NSTextView?
            wait { view = text == "title" ? views(HighlightNSTextView.self).first : views(NotesNSTextView.self).first; return view != nil }
            let field = try XCTUnwrap(view, "the \(text) of \(card)")
            spin(0.4)
            hover(field)
            spin()
            XCTAssertEqual(pointer, "I-beam", "on the \(text) of \(card)")
            close()
            wait { field.window == nil }
            XCTAssertNil(field.window, "\(card) is closed by \(way)")
            spin()
            XCTAssertEqual(pointer, "arrow", "\(card) closed by \(way) over its \(text), the mouse at rest")
            checkTheRestOfTheWindow("\(card) closed by \(way)")
            popouts.closeAll()
            wait { views(HighlightNSTextView.self).isEmpty }
        }
    }

    /// The mouse leaves a title for the dimmed window beside its card, whose click closes it. (Not made here: SwiftUI takes no tap that would first
    /// bring its window to the front, and a test's window never is.)
    func testBesideACard() throws {
        try openTheApp()
        let stage = try XCTUnwrap(stage), popouts = try XCTUnwrap(stage.popouts)
        for card in ["quick add", "the editor"] {
            if card == "quick add" { popouts.openQuickAdd(.inbox) } else { popouts.open(try XCTUnwrap(stage.context.fetch(FetchDescriptor<TaskItem>()).first)) }
            var title: HighlightNSTextView?
            wait { title = views(HighlightNSTextView.self).first; return title != nil }
            spin(0.4)
            hover(try XCTUnwrap(title))
            spin()
            XCTAssertEqual(pointer, "I-beam", "on the title of \(card)")
            MadeUpMouse.move(in: window, to: NSPoint(x: 950, y: 80))
            spin(0.02)
            XCTAssertEqual(pointer, "arrow", "on the dimmed window beside \(card)")
            popouts.closeAll()
            wait { views(HighlightNSTextView.self).isEmpty }
            XCTAssertEqual(pointer, "arrow")
            checkTheRestOfTheWindow("\(card) closed by a click")
        }
    }

    /// And a card that opens under a mouse at rest: the I-beam, though it does not move.
    func testATextThatComesUnderTheMouseHasItsPointerAtOnce() throws {
        try openTheApp()
        let popouts = try XCTUnwrap(stage?.popouts)
        popouts.openQuickAdd(.inbox)
        var title: HighlightNSTextView?
        wait { title = views(HighlightNSTextView.self).first; return title != nil }
        spin(0.4)
        hover(try XCTUnwrap(title)) // it has come to its place
        let place = middle(try XCTUnwrap(title))
        popouts.closeAll()
        wait { views(HighlightNSTextView.self).isEmpty }
        MadeUpMouse.move(in: window, to: place)
        spin()
        XCTAssertEqual(pointer, "arrow", "over the list")
        popouts.openQuickAdd(.inbox)
        wait { pointer == "I-beam" }
        XCTAssertEqual(pointer, "I-beam", "the title came under it")
        // Return adds the task and empties the card, which stays: the mouse is still on its title.
        stage.flatMap { try? $0.type("Milk") }
        try stage?.pressReturn()
        spin(0.3)
        XCTAssertEqual(pointer, "I-beam")
    }

    // MARK: What lies over a text

    /// The title under a picker's card and a toast, the sidebar's search field under quick add: the pointer is that of what one sees, also when it comes
    /// up over a mouse at rest, and the text's again when it goes.
    func testWhatLiesOverATextTakesItsPointer() throws {
        try openTheApp()
        let popouts = try XCTUnwrap(stage?.popouts)
        let search = try XCTUnwrap(views(NSTextField.self).first { $0.isEditable }, "the sidebar's search field")
        hover(search)
        NSCursor.iBeam.set() // its cursor rect
        spin()
        XCTAssertEqual(pointer, "I-beam", "on the search field")
        popouts.openQuickAdd(.inbox)
        wait { !views(HighlightNSTextView.self).isEmpty }
        spin(0.3)
        XCTAssertEqual(pointer, "arrow", "under quick add's backdrop, at rest")
        MadeUpMouse.move(in: window, to: NSPoint(x: middle(search).x + 3, y: middle(search).y))
        NSCursor.iBeam.set() // the field is still there, and so is its rect
        spin(0.02)
        XCTAssertEqual(pointer, "arrow", "moving under it")
        popouts.closeAll()
        wait { views(HighlightNSTextView.self).isEmpty }
        wait { pointer == "I-beam" }
        XCTAssertEqual(pointer, "I-beam", "the search field is under it again")

        // A title and a description, each under a picker's card. (Up to 1.0.3 the description knew nothing of what lay over it.)
        let task = try XCTUnwrap(stage?.context.fetch(FetchDescriptor<TaskItem>()).first)
        task.notes = "Two lines\nof a description"
        for text in ["title", "description"] {
            if text == "title" { popouts.openQuickAdd(.inbox) } else { popouts.open(task) }
            var found: NSTextView?
            wait { found = text == "title" ? views(HighlightNSTextView.self).first : views(NotesNSTextView.self).first; return found != nil }
            spin(0.4)
            let field = try XCTUnwrap(found, text)
            hover(field) // it has come to its place
            let place = field.convert(NSPoint(x: 30, y: field.bounds.midY), to: nil)
            MadeUpMouse.move(in: window, to: place)
            spin()
            XCTAssertEqual(pointer, "I-beam", "on the \(text)")
            let layer = try XCTUnwrap(PickerLayerHost.host(in: window)), owner = PickerPortalView()
            let chip = layer.convert(field.convert(field.bounds, to: nil), from: nil)
            for _ in 0..<2 {
                layer.show(owner: owner, kind: .priority, anchor: CGRect(x: chip.minX, y: chip.minY - 60, width: 80, height: 20), card: AnyView(Color.gray.frame(height: 160)), dismiss: {})
                spin(0.1)
            }
            XCTAssertTrue(layer.convert(layer.model.cardFrame, to: nil).contains(place), "the card lies over the \(text)")
            XCTAssertEqual(pointer, "arrow", "a card came up over the \(text), the mouse at rest")
            for step in 1...3 {
                MadeUpMouse.move(in: window, to: NSPoint(x: place.x + CGFloat(step), y: place.y))
                XCTAssertEqual(pointer, "arrow", "the \(text) hears the mouse under the card and keeps still")
                spin(0.02)
                XCTAssertEqual(pointer, "arrow")
            }
            layer.hide(ownerID: ObjectIdentifier(owner))
            wait { pointer == "I-beam" }
            XCTAssertEqual(pointer, "I-beam", "the card has gone from over the \(text)")
            popouts.closeAll()
            wait { views(HighlightNSTextView.self).isEmpty }
        }
    }

    /// A sheet is a window of its own: its fields have their I-beam, the window under it has none, and none is left when it goes.
    func testASheet() throws {
        try openTheApp()
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        sheet.contentView = NSHostingView(rootView: ProjectEditorView(project: nil).slateSheet().modelContainer(container))
        let search = try XCTUnwrap(views(NSTextField.self).first { $0.isEditable })
        hover(search)
        NSCursor.iBeam.set()
        spin()
        XCTAssertEqual(pointer, "I-beam")
        sheet.alphaValue = 0
        window.beginSheet(sheet) { _ in }
        sheet.alphaValue = 0
        wait { window.attachedSheet === sheet }
        spin(0.4)
        XCTAssertEqual(pointer, "arrow", "the window under a sheet takes no word")
        let name = try XCTUnwrap(views(NSTextField.self, in: sheet.contentView!).first { $0.isEditable }, "the sheet's field")
        hover(name)
        NSCursor.iBeam.set()
        spin()
        XCTAssertEqual(pointer, "I-beam", "in the sheet")
        window.endSheet(sheet)
        sheet.orderOut(nil)
        MadeUpMouse.leave()
        spin()
        XCTAssertEqual(pointer, "arrow", "the sheet has gone from under the mouse")
        sheet.contentView = nil
        sheet.close()
    }

    // MARK: Text that scrolls, and text that can't be written in

    private func open(_ view: some View, size: NSSize) {
        window?.contentViewController = nil
        window?.close()
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: view.preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        spin(0.5)
    }

    @MainActor @Observable final class Words {
        var text = "Some words"
        var isEditable = true
        var isFocused = false
        let formatter = NotesFormatter()
    }

    func testAMouseAtRestAndATextThatScrolls() throws {
        struct Page: View {
            @Bindable var words: Words
            var body: some View {
                ScrollView {
                    VStack(spacing: 0) {
                        NotesField(placeholder: "", text: $words.text, focus: $words.isFocused, formatter: words.formatter, onSubmit: {}).frame(height: 40)
                        ForEach(0..<20) { Text("\($0)").frame(maxWidth: .infinity).frame(height: 40) }
                    }
                }
            }
        }
        open(Page(words: Words()), size: NSSize(width: 300, height: 200))
        let text = try XCTUnwrap(views(NotesNSTextView.self).first), scroll = try XCTUnwrap(text.enclosingScrollView?.superview?.enclosingScrollView)
        hover(text)
        spin()
        XCTAssertEqual(pointer, "I-beam")
        for (offset, expected) in [(120.0, "arrow"), (0, "I-beam"), (60, "arrow"), (4, "I-beam")] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            wait { pointer == expected }
            XCTAssertEqual(pointer, expected, "scrolled to \(offset)")
        }
    }

    /// Never an I-beam where one can't write: a shared task's description that its reader may not change (its links have the hand), a field that is
    /// off, words that can only be selected.
    func testWhereOneCannotWriteThereIsNoIBeam() throws {
        struct Page: View {
            @Bindable var words: Words
            @State private var field = "A field"
            var body: some View {
                VStack(spacing: 0) {
                    NotesField(placeholder: "", text: $words.text, focus: $words.isFocused, formatter: words.formatter, isEditable: words.isEditable, onSubmit: {}).frame(height: 40)
                    TextField("", text: $field).textFieldStyle(.plain).disabled(!words.isEditable).frame(height: 40)
                    Text("Words that can be selected and copied").textSelection(.enabled).frame(height: 40).frame(maxWidth: .infinity)
                }
            }
        }
        let words = Words()
        words.text = "[a link](https://example.org) and more words"
        open(Page(words: words), size: NSSize(width: 300, height: 120))
        let text = try XCTUnwrap(views(NotesNSTextView.self).first)
        window.makeFirstResponder(nil) // a window gives its first text the keyboard
        let link = text.convert(NSPoint(x: 10, y: 8), to: nil), more = text.convert(NSPoint(x: 90, y: 8), to: nil)
        let field = NSPoint(x: 40, y: 60), selectable = NSPoint(x: 150, y: 20)
        func at(_ place: NSPoint) -> String {
            MadeUpMouse.move(in: window, to: place)
            NSCursor.iBeam.set() // whoever else may think so
            spin(0.02)
            return pointer
        }
        XCTAssertEqual(at(more), "I-beam")
        XCTAssertEqual(at(link), "hand", "a click opens it while the text is not being written in")
        XCTAssertEqual(at(field), "I-beam")
        XCTAssertEqual(at(selectable), "arrow")
        words.isEditable = false
        spin(0.2)
        XCTAssertEqual(at(more), "arrow", "nothing can be written there")
        XCTAssertEqual(at(link), "hand", "its links still open")
        XCTAssertEqual(at(field), "arrow", "a field that is off")
        MadeUpMouse.move(in: window, to: more)
        spin(0.02)
        XCTAssertEqual(pointer, "arrow", "the hand goes with the link")
    }

    /// A pointer somebody else has put up is theirs: the split view's between the columns, a link's.
    func testAPointerOfSomebodyElseIsLeftAlone() throws {
        try openTheApp()
        MadeUpMouse.move(in: window, to: NSPoint(x: 700, y: 60))
        for cursor in [NSCursor.resizeLeftRight, .openHand, .pointingHand] {
            cursor.set()
            PointerKeeper.look()
            spin(0.1)
            XCTAssertEqual(NSCursor.current, cursor)
        }
    }

    /// A selection drawn with the mouse goes on outside its text, and its I-beam with it, until the button is let go.
    func testASelectionThatIsDrawnKeepsItsPointer() throws {
        let words = Words()
        open(NotesField(placeholder: "", text: .constant("Some words"), focus: .constant(false), formatter: words.formatter, onSubmit: {}).frame(maxHeight: .infinity, alignment: .top),
             size: NSSize(width: 300, height: 120))
        let text = try XCTUnwrap(views(NotesNSTextView.self).first), was = PointerKeeper.isPressed
        defer { PointerKeeper.isPressed = was }
        hover(text)
        spin()
        PointerKeeper.isPressed = { true }
        MadeUpMouse.move(in: window, to: NSPoint(x: 100, y: 10))
        spin()
        XCTAssertEqual(pointer, "I-beam", "the button is down")
        PointerKeeper.isPressed = { false }
        spin()
        XCTAssertEqual(pointer, "arrow", "and up")
    }

    // MARK: Every field of the app

    private struct TimeStep: View {
        @AccessibilityFocusState private var spoken: DateMenuRow.ID?
        var body: some View { DateMenuTimeStep(time: PickerTime(hour: 9, minute: 0), spoken: $spoken, onTime: { _ in }, back: {}) }
    }

    /// Each card, sheet and page of the Mac with a text in it, one after the other: on each of its fields the I-beam, beside it an arrow, and an arrow when
    /// it goes from under the mouse.
    func testEveryFieldOfTheApp() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        Self.kept.append(container)
        TaskActions.seedDemoDataIfRequested(in: context, arguments: ["-seedDemoData"], storeName: "demo")
        let task = try XCTUnwrap(try context.fetch(FetchDescriptor<TaskItem>()).first { !$0.isCompleted })
        task.notes = "A description\nof two lines"
        let project = try context.fetch(FetchDescriptor<Project>()).first, label = try context.fetch(FetchDescriptor<TaskLabel>()).first
        let suite = "PointerTests", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.openQuickAdd(.inbox)
        var draft = QuickAddDraft(context: .inbox, text: "Walk on Saturday")
        for extra in [QuickAddDraft.Extra.description, .subtasks, .location] { draft.reveal(extra) }
        QuickAddDraftStore.save(draft, card: try XCTUnwrap(popouts.state.quickAdd?.id), to: defaults)
        let date = Date()
        let places: [(String, AnyView, Int)] = [
            ("quick add with everything", AnyView(QuickAddPopout(context: .inbox, onClose: {})), 4),
            ("the editor", AnyView(TaskPopout(task: task)), 2),
            ("the Group card", AnyView(ProjectChipPopover(projects: project.map { [$0] } ?? [], selectedName: nil) { _ in }), 1),
            ("the labels card", AnyView(LabelsChipPopover(labels: label.map { [$0] } ?? [], selected: [], onToggle: { _ in })), 1),
            ("the location card", AnyView(LocationChipPopover(name: nil, onSave: { _ in })), 1),
            ("the reminder card", AnyView(ReminderPickerCard(day: date, time: PickerTime(hour: 9, minute: 0), offsetMinutes: 15, defaultOffsetMinutes: 0, now: date,
                                                             onTime: { _ in }, onClear: {}, onOffset: { _ in }, reminderDate: nil, onMoment: { _ in })), 0),
            ("the repeat card", AnyView(RepeatCustomCard(rule: nil, day: date, onCancel: {}, onDone: { _ in })), 0),
            ("the date menu's time", AnyView(TimeStep()), 1),
            ("a new Group", AnyView(ProjectEditorView(project: nil)), 1),
            ("the color wheel", AnyView(HITColorWheel(selection: .constant("#5E81F4"), preview: HITColorPreview(symbol: "circle.fill", name: "Home"))), 1),
            ("a new label", AnyView(LabelEditorView(label: nil)), 1),
            ("a new filter", AnyView(FilterEditorView(filter: nil)), 2),
            ("a new switch", AnyView(SwitchCard(editing: nil, style: .inline, onClose: {}, onSaved: { _ in })), 1),
            ("a new Switchboard", AnyView(SwitchboardCard(editing: nil, style: .inline, onClose: {}, onSaved: { _ in })), 1),
            ("Completed's search", AnyView(CompletedSearchField(text: .constant(""))), 1),
            ("Review Inbox", AnyView(InboxProcessView(selectedTask: .constant(nil))), 0),
        ] + SettingsPage.allCases.map { page in ("Settings, \(page)", AnyView(ScrollView { VStack { SettingsPageContent(page: page) } }), 0) }
        var found: [String] = []
        for (what, view, least) in places {
            open(view.frame(width: 480).frame(maxHeight: .infinity, alignment: .top).background(Theme.surface).environment(popouts).modelContainer(container),
                 size: NSSize(width: 520, height: 700))
            let fields = views(NSTextField.self).filter { $0.isEditable && $0.isEnabled } as [NSView] + views(NSTextView.self).filter { $0.isEditable && !$0.isFieldEditor }
            let seen = fields.filter { reaches($0, at: middle($0), in: root) }
            XCTAssertGreaterThanOrEqual(seen.count, least, "\(what): its fields")
            for field in seen {
                found.append(what)
                hover(field)
                PointerKeeper.look()
                spin(0.02)
                XCTAssertEqual(pointer, "I-beam", "\(what), on \(type(of: field))")
                let frame = field.convert(field.bounds, to: nil)
                for beside in [NSPoint(x: frame.midX, y: frame.maxY + 4), NSPoint(x: frame.midX, y: frame.minY - 4)] {
                    let hit = root.hitTest(beside)
                    guard !fields.contains(where: { hit?.isDescendant(of: $0) ?? false }) else { continue }
                    MadeUpMouse.move(in: window, to: beside)
                    spin(0.02)
                    XCTAssertEqual(pointer, "arrow", "\(what), beside \(type(of: field))")
                }
            }
            if let last = seen.last {
                hover(last)
                PointerKeeper.look()
                spin(0.02)
                window.contentViewController = NSViewController()
                window.contentViewController?.view = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 700))
                spin()
                XCTAssertEqual(pointer, "arrow", "\(what) has gone from under the mouse")
            }
        }
        print("PointerTests: \(found.count) fields in \(Set(found).count) places")
    }
}
#endif
