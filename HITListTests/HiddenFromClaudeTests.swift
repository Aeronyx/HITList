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

/// The label that hides a task from Claude is told apart wherever a label is shown, and only while it does what it says (round 45, brief 244;
/// George: "Give the @private label a different highlight or some other distinguisher so the user knows it's understood when typed"), and
/// quietly (round 46: "I just also liked when it was grey as a tag on the tasks, the blue is pretty but too bright").
@MainActor
final class HiddenFromClaudeTests: XCTestCase {
    private var defaults: UserDefaults!
    private var settings: ClaudeSettings!
    private var before: HiddenFromClaude!
    private static let suite = "HiddenFromClaudeTests"

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: Self.suite)
        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suite))
        settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        before = HiddenFromClaude.shared
        HiddenFromClaude.shared = HiddenFromClaude(settings: settings)
    }

    override func tearDown() async throws {
        HiddenFromClaude.shared = before
        defaults.removePersistentDomain(forName: Self.suite)
    }

    private var hidden: HiddenFromClaude { HiddenFromClaude.shared }

    private func wait(_ seconds: TimeInterval) {
        #if os(macOS)
        EventLoop.wait(seconds)
        #else
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        #endif
    }

    private func set(_ isAllowed: Bool, _ rule: ClaudeAccessRule = ClaudeAccessRule(mode: .allExceptHidden)) {
        settings.isAllowed = isAllowed
        settings.rule = rule
        hidden.refresh()
    }

    private func parser() -> QuickAddParser { QuickAddParser(knownProjects: ["Home"], knownLabels: ["errands", "Not for Claude"]) }

    private func tokens(_ text: String) -> [QuickAddToken] { parser().parse(text).tokens }

    // MARK: Which label it is

    func testOnlyTheLabelThatHidesNowIsMarked() {
        set(false)
        XCTAssertFalse(hidden.hides("private"), "Claude integration is off: a label like any other")
        set(true)
        for name in ["private", "Private", "PRIVATE", "@private"] { XCTAssertTrue(hidden.hides(name), name) }
        for name in ["privat", "privately", "claude", "errands", ""] { XCTAssertFalse(hidden.hides(name), name) }
        set(true, ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "secret"))
        XCTAssertTrue(hidden.hides("secret"), "its name is the person's own choice")
        XCTAssertFalse(hidden.hides("private"), "and this one hides nothing any more")
        // "Only tasks with @claude": one that is @private as well stays hidden, as Settings says there.
        set(true, ClaudeAccessRule(mode: .onlyShared))
        XCTAssertTrue(hidden.hides("private"))
        XCTAssertFalse(hidden.hides("claude"))
        // One name for both shares there, and hides nothing.
        set(true, ClaudeAccessRule(mode: .onlyShared, hiddenLabel: "claude"))
        XCTAssertFalse(hidden.hides("claude"))
        set(true, ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "Not for Claude"))
        XCTAssertTrue(hidden.hides("Not for Claude"), "several words, as a card or an import has them")
    }

    /// Settings are written in several places (the page, a restore, another window): whoever writes them, what is on the screen follows.
    func testASettingThatChangesIsSeenAtOnce() {
        set(false)
        ClaudeSettings(defaults: defaults, storeSuffix: nil).isAllowed = true
        wait(0.05)
        XCTAssertTrue(hidden.hides("private"), "switched on")
        ClaudeSettings(defaults: defaults, storeSuffix: nil).rule = ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "secret")
        wait(0.05)
        XCTAssertFalse(hidden.hides("private"), "another name")
        XCTAssertTrue(hidden.hides("secret"))
        ClaudeSettings(defaults: defaults, storeSuffix: nil).isAllowed = false
        wait(0.05)
        XCTAssertFalse(hidden.hides("secret"), "switched off")
    }

    // MARK: In the text

    /// Marked the moment it is complete, and not a letter before.
    func testTheTokenIsReadAsTheParserReadsIt() {
        set(true)
        func marked(_ text: String) -> [String] { tokens(text).filter(\.hidesFromClaude).map(\.text) }
        XCTAssertEqual(marked("Call the doctor @privat"), [])
        XCTAssertEqual(marked("Call the doctor @private"), ["@private"])
        XCTAssertEqual(marked("Call the doctor @Private tomorrow"), ["@Private"])
        XCTAssertEqual(marked("Call the doctor @privately"), [])
        XCTAssertEqual(marked("Call @errands the doctor #Home tomorrow p1"), [])
        XCTAssertEqual(marked("Call the doctor @private, then rest").count, 1, "a comma ends it")
        set(true, ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "Not for Claude"))
        XCTAssertEqual(marked("Call the doctor @\"Not for Claude\" tomorrow").count, 1, "with its quotes")
        set(false)
        XCTAssertEqual(marked("Call the doctor @private"), [])
    }

    /// A box of its own, light gray, where every other phrase has a color: seen beside another label, and as the last letter is typed.
    func testItsBoxHasNoColorAndIsItsOwn() throws {
        let text = "Call @errands @private tomorrow"
        func colors() -> [Color] { tokens(text).map { PopoutTint.token($0, priority: .p4) } }
        func boxes() -> [Int] { TokenHighlightField.groups(tokens(text), in: text, priority: .p4) }
        set(false)
        XCTAssertEqual(colors()[0], colors()[1], "two labels")
        XCTAssertEqual(boxes(), [0, 0, 1])
        set(true)
        XCTAssertEqual(colors()[0], PopoutTint.label)
        XCTAssertEqual(colors()[1], HiddenFromClaude.highlight)
        XCTAssertEqual(boxes(), [0, 1, 2])
        for tint in [PopoutTint.label, PopoutTint.today, PopoutTint.project] + Priority.allCases.map(\.color) {
            XCTAssertNotEqual(tint, HiddenFromClaude.highlight)
        }
        func strength(_ color: Color) -> Float {
            let parts = color.resolve(in: EnvironmentValues())
            return max(parts.red, parts.green, parts.blue) - min(parts.red, parts.green, parts.blue)
        }
        XCTAssertLessThan(strength(HiddenFromClaude.highlight), 0.06, "gray")
        XCTAssertGreaterThan(strength(PopoutTint.label), 0.4, "and the step from “@privat” is from orange")
        XCTAssertEqual(HiddenFromClaude.gray, Theme.secondaryText, "everywhere else the gray of a row's small things")
    }

    // MARK: Drawn

    @Observable final class Words {
        var text: String
        var isFocused = false
        init(_ text: String) { self.text = text }
    }

    private struct Title: View {
        @Bindable var words: Words
        let parser: QuickAddParser
        var body: some View {
            let parsed = parser.parse(words.text, mode: .live)
            TokenHighlightField(placeholder: "Task Name", text: $words.text, tokens: parsed.tokens, priority: parsed.priority, focus: $words.isFocused,
                                bordered: false, onDisable: { _ in }, onSubmit: {})
                .frame(width: 300)
                .padding(20)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    #if os(iOS)
    private func title(_ words: Words) throws -> (layout: HighlightLayoutManager, text: HighlightUITextView, close: () -> Void) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 340, height: 300)
        window.rootViewController = UIHostingController(rootView: Title(words: words, parser: parser()))
        window.makeKeyAndVisible()
        func find(_ view: UIView) -> HighlightUITextView? { (view as? HighlightUITextView) ?? view.subviews.lazy.compactMap(find).first }
        for _ in 0..<60 where find(window)?.bounds.width ?? 0 == 0 { wait(0.05) }
        let view = try XCTUnwrap(find(window))
        return (view.highlightLayout, view, { window.isHidden = true; window.rootViewController = nil })
    }
    #else
    private func title(_ words: Words) throws -> (layout: HighlightLayoutManager, text: HighlightNSTextView, close: () -> Void) {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 340, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Title(words: words, parser: parser()))
        window.makeKeyAndOrderFront(nil)
        func find(_ view: NSView) -> HighlightNSTextView? { (view as? HighlightNSTextView) ?? view.subviews.lazy.compactMap(find).first }
        for _ in 0..<60 where window.contentView.flatMap(find)?.bounds.width ?? 0 == 0 { wait(0.05) }
        let view = try XCTUnwrap(window.contentView.flatMap(find))
        return (view.highlightLayout, view, { window.contentView = nil; window.close() })
    }
    #endif

    /// Nothing in the line moves as the label is understood or as one types on: the lock takes the room of the "@", which stays a letter for the caret, a
    /// copy and VoiceOver.
    func testTheLockTakesTheRoomOfTheAt() throws {
        set(true)
        let words = Words("Call the doctor @privat")
        let field = try title(words)
        defer { field.close() }
        let at = ("Call the doctor " as NSString).length
        func places() -> [CGPoint] { (0..<field.layout.numberOfGlyphs).map { field.layout.location(forGlyphAt: $0) } }
        let typed = places()
        words.text += "e"
        for _ in 0..<40 where field.layout.runs.first?.locks != [0] { wait(0.05) }
        let run = try XCTUnwrap(field.layout.runs.first)
        XCTAssertEqual(run.locks, [0])
        XCTAssertEqual(run.range, NSRange(location: at, length: 8))
        XCTAssertEqual(Array(places().prefix(typed.count)), typed, "no letter moves")
        let glyph = field.layout.glyphIndexForCharacter(at: at), container = try XCTUnwrap(field.layout.textContainers.first)
        let letter = field.layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let image = try XCTUnwrap(HiddenFromClaude.lock(size: 14)), lock = field.layout.lockFrame(glyph, size: image.size)
        XCTAssertGreaterThanOrEqual(lock.minX, letter.minX, "within the letter's own room")
        XCTAssertLessThanOrEqual(lock.maxX, letter.maxX)
        XCTAssertGreaterThanOrEqual(lock.minY, letter.minY)
        XCTAssertLessThanOrEqual(lock.maxY, letter.maxY)
        // One more letter and it is another label.
        words.text += "ly"
        for _ in 0..<40 where field.layout.runs.first?.locks != [] { wait(0.05) }
        XCTAssertEqual(field.layout.runs.first?.locks, [])
        // The setting goes while the card is open.
        words.text = "Call the doctor @private "
        for _ in 0..<40 where field.layout.runs.first?.locks != [0] { wait(0.05) }
        XCTAssertEqual(field.layout.runs.first?.locks, [0])
        set(false)
        for _ in 0..<40 where field.layout.runs.first?.locks != [] { wait(0.05) }
        XCTAssertEqual(field.layout.runs.first?.locks, [], "a label like any other at once")
        XCTAssertEqual(field.layout.runs.count, 1)
    }

    // MARK: The chips

    /// One chip for the labels, and one of its own for the label that hides, which says so. Alone it has the first chip: the labels card hangs from that one.
    func testTheChips() {
        set(true)
        XCTAssertEqual(LabelChips([]), LabelChips.made([], false, []))
        XCTAssertEqual(LabelChips(["errands", "home"]), .made(["errands", "home"], false, []))
        XCTAssertEqual(LabelChips(["private"]), .made(["private"], true, []))
        XCTAssertEqual(LabelChips(["private", "errands"]), .made(["errands"], false, ["private"]))
        XCTAssertEqual(ChipSpeech.labels(["private"], hides: true), "Labels: private, hidden from Claude")
        XCTAssertEqual(ChipSpeech.labels(["errands"]), "Labels: errands")
        set(false)
        XCTAssertEqual(LabelChips(["private", "errands"]), .made(["private", "errands"], false, []))
        XCTAssertEqual(LabelChips(["private"]), .made(["private"], false, []))
    }

    /// Several lines pasted at once: the question before they are added marks the ones that will be hidden.
    func testSeveralTasks() throws {
        set(true)
        let question = try XCTUnwrap(PastedQuestion("Milk\nCall the doctor @private\nBread @errands", into: QuickAddDraft(context: .inbox),
                                                    at: NSRange(location: 0, length: 0), parser: parser()))
        XCTAssertEqual(question.first.map { $0.labels.contains(where: hidden.hides) }, [false, true, false])
    }

    // MARK: A row

    /// The lock stands at the end of the title's line, and the label is not written out: no row is higher for it, and the title gives way.
    func testARowsLockNeedsNoLineOfItsOwn() throws {
        let container = ModelContainerFactory.preview(), now = Date()
        let task = TaskItem(title: "Call the doctor", dueDate: now)
        container.mainContext.insert(task)
        task.labels = [try TaskActions.findOrCreateLabel(named: "errands", in: container.mainContext),
                       try TaskActions.findOrCreateLabel(named: "private", in: container.mainContext)]
        set(true)
        XCTAssertTrue(task.isHiddenFromClaude)
        XCTAssertEqual(task.labelsInARow.map(\.name), ["errands"])
        set(false)
        XCTAssertFalse(task.isHiddenFromClaude)
        XCTAssertEqual(task.labelsInARow.map(\.name), ["errands", "private"], "a label like any other")
        #if os(macOS)
        func height() -> CGFloat {
            let host = NSHostingView(rootView: TaskRow(task: task, now: now, onToggleCompletion: {}).frame(width: 320).modelContainer(container))
            host.frame.size = CGSize(width: 320, height: 400)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        #else
        func height() -> CGFloat {
            UIHostingController(rootView: TaskRow(task: task, now: now, onToggleCompletion: {}).frame(width: 320).modelContainer(container)).sizeThatFits(in: CGSize(width: 320, height: 400)).height
        }
        #endif
        set(false)
        let plain = height()
        set(true)
        XCTAssertEqual(height(), plain)
        XCTAssertGreaterThan(plain, 20)
        // A title that fills its line to the end breaks before the lock.
        set(false)
        while height() == plain { task.title += " x" }
        task.title.removeLast(2)
        XCTAssertEqual(height(), plain, "one line, and full")
        set(true)
        XCTAssertGreaterThan(height(), plain)
    }

    func testTheRowSaysIt() throws {
        let container = ModelContainerFactory.preview(), now = Date()
        let task = TaskItem(title: "Call the doctor")
        container.mainContext.insert(task)
        let secret = try TaskActions.findOrCreateLabel(named: "private", in: container.mainContext)
        func said() -> String { TaskRowSpeech.value(TaskRow(task: task, now: now, onToggleCompletion: {}).speechParts) }
        task.labels = [secret]
        set(true)
        XCTAssertEqual(said(), "hidden from Claude", "the lock, not the label")
        XCTAssertFalse(TaskRow.hasMeta(task, hidesDay: false, showProject: true, now: now), "and nothing on the second line")
        task.labels = [secret, try TaskActions.findOrCreateLabel(named: "errands", in: container.mainContext)]
        XCTAssertEqual(said(), "label errands, hidden from Claude")
        set(false)
        XCTAssertEqual(said(), "labels errands, private")
        XCTAssertTrue(TaskRow.hasMeta(task, hidesDay: false, showProject: true, now: now))
    }
}

private extension LabelChips {
    static func made(_ first: [String], _ firstHides: Bool, _ second: [String]) -> LabelChips {
        var chips = LabelChips([])
        (chips.first, chips.firstHides, chips.second) = (first, firstHides, second)
        return chips
    }
}
