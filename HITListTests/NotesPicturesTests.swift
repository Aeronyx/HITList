import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

#if os(macOS)
import AppKit

/// Pictures of a description with everything in it on the Mac (round 44, brief 232), drawn by the test host into bitmaps as
/// `MacPicturesTests` does, and on demand like those:
///
///     TEST_RUNNER_HITLIST_MAC_PICTURES=1 xcodebuild test … -only-testing:HITListTests/NotesPicturesTests
@MainActor
final class NotesPicturesTests: XCTestCase {
    private var container: ModelContainer!
    private var window: NSWindow!

    static let notes = """
        The plan for **Saturday**, as *agreed* with <u>everyone</u>; the ~~old one~~ is off.
        - Tickets, printed, for all four of us and for the two who come later in the afternoon
            - one each, `PLAT-7`
        - The cooler
        1. Meet at the station
        2. Map: [the walk](https://example.org/walk) or https://example.org/map

        Back by six.
        """

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MAC_PICTURES"] != nil, "on demand")
        container = ModelContainerFactory.preview()
        for model in try container.mainContext.fetch(FetchDescriptor<TaskItem>()) { container.mainContext.delete(model) }
        for model in try container.mainContext.fetch(FetchDescriptor<Project>()) { container.mainContext.delete(model) }
        try container.mainContext.save()
        TaskActions.seedDemoDataIfRequested(in: container.mainContext, arguments: ["-seedDemoData"], storeName: "demo")
    }

    override func tearDown() async throws {
        window?.contentViewController = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        container = nil
    }

    private func spin(_ seconds: TimeInterval) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func open<V: View>(_ view: V, size: NSSize) async {
        let controller = NSHostingController(rootView: view.preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body).modelContainer(container))
        controller.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size), styleMask: [.titled, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        window.contentViewController = controller
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        window.makeKeyAndOrderFront(nil)
        await spin(1.2)
    }

    private func picture(_ name: String) throws {
        let frame = try XCTUnwrap(window.contentView)
        frame.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(frame.bounds.width * 2), pixelsHigh: Int(frame.bounds.height * 2),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = frame.bounds.size
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let attachment = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func field() throws -> NotesNSTextView {
        func first(in view: NSView) -> NotesNSTextView? { (view as? NotesNSTextView) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }
        return try XCTUnwrap(window.contentView.flatMap(first))
    }

    /// The whole window, and the controllers it came with: SwiftUI makes one more than it draws the cards of, and does not say which.
    private func openTheApp() async -> [PopoutController] {
        let before = Set(PopoutController.live.map(ObjectIdentifier.init))
        await open(ContentView(), size: NSSize(width: 1120, height: 740))
        return PopoutController.live.filter { !before.contains(ObjectIdentifier($0)) }
    }

    func testPicturesOfTheEditor() async throws {
        let task = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)])).first { !$0.isCompleted })
        task.notes = Self.notes
        try container.mainContext.save()
        let controllers = await openTheApp()
        controllers.forEach { $0.open(task) }
        await spin(1)
        try picture("mac editor resting")
        let field = try field()
        window.makeFirstResponder(field)
        field.selection = (field.string as NSString).range(of: "Saturday")
        await spin(0.4)
        try picture("mac editor bold selected")
        field.selection = NSRange(location: (field.string as NSString).range(of: "one each").location, length: 0)
        await spin(0.4)
        try picture("mac editor in a list")
    }

    /// The smallest window, whose edge cuts the panel.
    func testPictureOfTheEditorInTheSmallestWindow() async throws {
        let task = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)])).first { !$0.isCompleted })
        task.notes = Self.notes + "\n" + Self.notes
        let before = Set(PopoutController.live.map(ObjectIdentifier.init))
        await open(ContentView(), size: NSSize(width: 760, height: 560))
        PopoutController.live.filter { !before.contains(ObjectIdentifier($0)) }.forEach { $0.open(task) }
        await spin(1)
        window.makeFirstResponder(try field())
        try field().selection = NSRange(location: 0, length: 0)
        await spin(0.5)
        try picture("mac editor in the smallest window")
    }

    func testPicturesOfQuickAdd() async throws {
        let controllers = await openTheApp()
        for (name, notes) in [("empty", ""), ("written", Self.notes)] {
            var draft = QuickAddDraft(context: .inbox, text: "Walk on Saturday")
            draft.reveal(.description)
            draft.notes = notes
            for popouts in controllers {
                popouts.openQuickAdd(.inbox)
                popouts.state.quickAdd.map { QuickAddDraftStore.save(draft, card: $0.id, to: popouts.draftDefaults) }
                await spin(0.6)
            }
            await spin(0.6)
            try picture("mac quick add \(name) resting")
            window.makeFirstResponder(try field())
            await spin(0.4)
            try picture("mac quick add \(name) writing")
            controllers.forEach { $0.closeQuickAdd() }
            await spin(0.6)
        }
    }

    func testPicturesOfASharedTask() async throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Shared Tasks"), task = try store.addTask(to: list.id, title: "Book the cabin by the lake", notes: Self.notes)
        let popouts = PopoutController(draftDefaults: try XCTUnwrap(UserDefaults(suiteName: "notes-pictures")), center: NotificationCenter(),
                                       sharedRows: SharedRows(store: { store }))
        let ref = SharedTaskRef(taskID: task.id, listID: list.id)
        popouts.openShared(ref)
        await open(PanelBackdrop(onDismiss: {}) { SharedTaskPopout(ref: ref).panelChrome() }.environment(popouts).background(Theme.background),
                   size: NSSize(width: 900, height: 740))
        try picture("mac shared resting")
        window.makeFirstResponder(try field())
        await spin(0.5)
        try picture("mac shared writing")
    }

    /// The label that hides a task from Claude (brief 244): as it is typed, on its chips, in the labels card and in a row; and the same words
    /// with Claude integration off, where it is a label like any other.
    func testPicturesOfTheLabelThatHidesFromClaude() async throws {
        let suite = "notes-pictures-claude", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let settings = ClaudeSettings(defaults: defaults, storeSuffix: nil), before = HiddenFromClaude.shared
        settings.isAllowed = true
        settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        HiddenFromClaude.shared = HiddenFromClaude(settings: settings)
        defer {
            HiddenFromClaude.shared = before
            defaults.removePersistentDomain(forName: suite)
        }
        let context = container.mainContext, label = try TaskActions.findOrCreateLabel(named: "private", in: context)
        let tasks = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)])).filter { !$0.isCompleted }
        for task in tasks where ["Gym", "Buy groceries"].contains(task.title) { task.labels = (task.labels ?? []) + [label] }
        try context.save()
        let controllers = await openTheApp()
        try picture("mac label in rows")
        func quickAdd(_ words: String, _ name: String) async throws {
            for popouts in controllers {
                popouts.openQuickAdd(.inbox)
                popouts.state.quickAdd.map { QuickAddDraftStore.save(QuickAddDraft(context: .inbox, text: words), card: $0.id, to: popouts.draftDefaults) }
                await spin(0.6)
            }
            await spin(0.6)
            try picture(name)
            controllers.forEach { $0.closeQuickAdd() }
            await spin(0.6)
        }
        try await quickAdd("Call the doctor @private tomorrow", "mac label typed")
        try await quickAdd("Call the doctor @errands @private tomorrow", "mac label typed beside another")
        for task in tasks where ["Gym", "Buy groceries"].contains(task.title) {
            controllers.forEach { $0.open(task) }
            await spin(1)
            try picture("mac label in the editor, \(task.title)")
            controllers.forEach { $0.closeAll() }
            await spin(0.6)
        }
        settings.isAllowed = false
        await spin(0.3)
        try await quickAdd("Call the doctor @errands @private tomorrow", "mac label typed, integration off")
        settings.isAllowed = true
        await spin(0.3)
        window.close()
        let labels = try context.fetch(FetchDescriptor<TaskLabel>(sortBy: [SortDescriptor(\.name)]))
        await open(LabelsChipPopover(labels: labels, selected: ["private"], onToggle: { _ in }).frame(width: 300).background(Theme.surface)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.background), size: NSSize(width: 340, height: 330))
        try picture("mac label in the labels card")
    }

    private struct ButtonsAlone: View {
        let formatter: NotesFormatter
        var body: some View { ZStack { if formatter.isUp { NotesFormatBar(formatter: formatter) } } }
    }

    func testPicturesOfTheButtons() async throws {
        let formatter = NotesFormatter()
        formatter.show(isWriting: true, style: [.bold, .underline], list: .number)
        await open(ButtonsAlone(formatter: formatter).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.surface),
                   size: NSSize(width: 320, height: 90))
        try picture("mac buttons lit from the start")
        formatter.show(isWriting: true, style: .italic, list: nil)
        await spin(0.4)
        try picture("mac buttons italic")
        formatter.show(isWriting: true, style: [.italic, .bold], list: nil)
        await spin(0.4)
        try picture("mac buttons bold italic")
        formatter.show(isWriting: false, style: [], list: nil)
        await spin(0.4)
        try picture("mac buttons gone")
        formatter.show(isWriting: true, style: [], list: nil)
        formatter.show(isWriting: true, style: .bold, list: nil)
        await spin(0.4)
        try picture("mac buttons come lit")
        formatter.show(isWriting: true, style: [.bold, .italic], list: .bullet)
        await spin(0.4)
        try picture("mac buttons then more")
        formatter.show(isWriting: false, style: [], list: nil)
        await spin(0.4)
        formatter.show(isWriting: true, style: [], list: nil)
        await spin(0.02)
        formatter.show(isWriting: true, style: .bold, list: nil)
        await spin(0.4)
        try picture("mac buttons lit while they come")
    }

    /// The board's card, as wide as in a day's column (`UpcomingBoard.cardWidth`).
    func testPictureOfTheSmallCard() async throws {
        let popouts = PopoutController(draftDefaults: try XCTUnwrap(UserDefaults(suiteName: "notes-pictures")), center: NotificationCenter())
        popouts.openQuickAdd(.inbox, placement: .floating)
        var draft = QuickAddDraft(context: .inbox, text: "Walk on Saturday")
        draft.reveal(.description)
        draft.notes = Self.notes
        QuickAddDraftStore.save(draft, card: try XCTUnwrap(popouts.state.quickAdd?.id), to: popouts.draftDefaults)
        await open(CompactQuickAddCard(context: .inbox, onClose: {}).environment(popouts).frame(width: 258).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Theme.background), size: NSSize(width: 310, height: 320))
        window.makeFirstResponder(try field())
        await spin(0.4)
        try picture("mac board card writing")
        popouts.closeQuickAdd()
    }
}
#endif
