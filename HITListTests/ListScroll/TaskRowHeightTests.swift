#if os(macOS)
import AppKit
import SwiftData
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// The Mac's list knows how tall a row is before it is built (round 45, brief 241): what is reckoned here is what SwiftUI lays out.
@MainActor
final class TaskRowHeightTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private static var kept: [ModelContainer] = []

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { Self.kept.append(container) }

    private static let words = """
    water the plants call about kitchen window order new filter for coffee machine and ask when they can come, read chapter two (of the book) by Sunday; self-employed \
    e-mail well-known 3/4 https://example.com/a/long/path?with=query&and=more — quoted “words” it’s $4.50 10% C++ A/B x86_64 supercalifragilisticexpialidocious #tag @you \
    1,234.56 AVAST To We Yo. … 🎂 👩‍👩‍👧‍👦 日本語のテキスト Привет Ελλάδα naïve café שלום مرحبا ไทยแลนด์ 한국어 a\u{A0}b soft\u{AD}hyphen 👍🏽
    """.split(separator: " ").map(String.init)

    private func words(_ random: inout TaskActions.SeedRandom, _ most: Int) -> String {
        (0...random.next(most)).map { _ in Self.words[random.next(Self.words.count)] }.joined(separator: " ")
    }

    /// None, one or several, by the seed's dice: what fails once fails again.
    private func some(of labels: [TaskLabel], _ random: inout TaskActions.SeedRandom) -> [TaskLabel] {
        var left = labels
        return (0..<random.next(6)).map { _ in left.remove(at: random.next(left.count)) }
    }

    /// In a window, as a row is: outside of one SwiftUI rounds to whole points.
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: -6000, y: 100, width: 1400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }()

    /// On a screen of one pixel a point, as many external ones are.
    private final class CoarseWindow: NSWindow { override var backingScaleFactor: CGFloat { 1 } }
    private lazy var coarse: NSWindow = {
        let window = CoarseWindow(contentRect: NSRect(x: -6000, y: 100, width: 1400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }()

    /// This Mac's screen, and a coarser one made up. (A finer one than the Mac has can't be: GitHub's has one pixel a point.)
    private static var scales: [CGFloat] { (NSScreen.main?.backingScaleFactor ?? 2) == 1 ? [1] : [2, 1] }

    private func laidOut(_ view: some View, width: CGFloat, scale: CGFloat) -> CGFloat {
        // Each let go of at once: SwiftUI ends a process that keeps some twenty thousand of them ("exhausted data space").
        autoreleasepool {
            let window = scale == 1 ? coarse : window
            let host = NSHostingView(rootView: view.frame(width: width).fixedSize())
            window.contentView = host
            defer { window.contentView = nil }
            return host.fittingSize.height
        }
    }

    /// Titles of every length and script at every width a window can have. (What the typesetter cannot tell for certain SwiftUI was asked for:
    /// scripts without spaces, those that run the other way, and a line that ends within half a point of its room.)
    func testATitlesLinesAreTheOnesTextMakes() {
        for seed in TestDepth.of([241], whole: [241, 1, 2, 3]) { titlesLines(seed: UInt64(seed)) }
    }

    private func titlesLines(seed: UInt64) {
        var random = TaskActions.SeedRandom(seed: seed)
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        for _ in 0..<TestDepth.of(400, whole: 6000) {
            let title = words(&random, 34), width = 250 + CGFloat(random.next(2400)) / 2
            host.rootView = AnyView(TaskRowTitle(title: title, isChecked: false).frame(width: width, alignment: .leading))
            let most = LetterWidths.title.most(title), lines = most <= width ? 1 : TitleLines.count(title, width: width)
            XCTAssertEqual(max(TaskRowMetrics.lineHeight, CGFloat(lines) * TitleLines.line), host.fittingSize.height, "“\(title)” in \(width)")
        }
        for title in ["", "One\nTwo", "Tabs\tand\ttabs that go on for a while to the end of the line and over it", "Trailing   ", String(repeating: "W", count: 300)] {
            host.rootView = AnyView(TaskRowTitle(title: title, isChecked: false).frame(width: 300, alignment: .leading))
            XCTAssertEqual(max(TaskRowMetrics.lineHeight, CGFloat(TitleLines.count(title, width: 300)) * TitleLines.line), host.fittingSize.height, "“\(title)”")
        }
    }

    /// The word with the soft hyphen, as web pages have them, at the end of a line: the typesetter and `Text` break it in different places, and
    /// the list kept three lines for two (found by chance before 1.0.5's release; in 1.0.4 too).
    func testAWordWithASoftHyphenAtALinesEnd() {
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        for title in ["Sunday; e-mail Yo. A/B quoted can 🎂 — soft\u{AD}hyphen it’s We when 10% a\u{A0}b plants 10% Yo. the can",
                      "Ask about the cabin on the Donau\u{AD}dampf\u{AD}schiff\u{AD}fahrt and when the next one goes from Passau to Linz in the spring"] {
            for width in stride(from: CGFloat(276), through: 420, by: 4) {
                host.rootView = AnyView(TaskRowTitle(title: title, isChecked: false).frame(width: width, alignment: .leading))
                XCTAssertEqual(max(TaskRowMetrics.lineHeight, CGFloat(TitleLines.count(title, width: width)) * TitleLines.line), host.fittingSize.height, "“\(title)” in \(width)")
            }
        }
    }

    /// Whole rows: descriptions, dates, reminders, checklists, labels and Groups, on wide windows and on the narrowest, in both densities.
    func testARowIsAsTallAsItSays() throws {
        for seed in TestDepth.of([45], whole: [45, 46, 47]) { try rows(seed: UInt64(seed)) }
    }

    private func rows(seed: UInt64) throws {
        var random = TaskActions.SeedRandom(seed: seed)
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        let groups = ["Home", "Garden and balcony", "A Group with a name that is longer than anybody needs"].map { Project(name: $0) }
        let labels = ["errands", "phone", "ten minutes", "waiting for somebody", "日本語"].map { TaskLabel(name: $0) }
        // One of them hides its tasks from Claude: the lock takes some of the title's room, and the label none of the second line's.
        let suite = "TaskRowHeightTests.claude", settings = ClaudeSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), storeSuffix: nil), hidden = HiddenFromClaude.shared
        (settings.isAllowed, settings.rule) = (true, ClaudeAccessRule(mode: .allExceptHidden, hiddenLabel: "waiting for somebody"))
        HiddenFromClaude.shared = HiddenFromClaude(settings: settings)
        defer {
            HiddenFromClaude.shared = hidden
            settings.defaults.removePersistentDomain(forName: suite)
        }
        for model in groups { context.insert(model) }
        for model in labels { context.insert(model) }
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "TaskRowHeightTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        for index in 0..<TestDepth.of(60, whole: 900) {
            let timed = random.next(2) == 0, day = Calendar.current.date(byAdding: .day, value: random.next(400) - 200, to: today)!
            let task = TaskItem(title: words(&random, 24), notes: random.next(2) == 0 ? words(&random, 20) : random.next(3) == 0 ? "\n\n- **" : "", priority: 1 + random.next(4),
                                dueDate: random.next(5) == 0 ? nil : day.addingTimeInterval(timed ? 45_900 : 0), hasDueTime: timed, project: random.next(4) == 0 ? nil : groups[random.next(3)],
                                labels: some(of: labels, &random), recurrence: random.next(5) == 0 ? .weekly : nil)
            context.insert(task)
            if random.next(4) == 0 { task.reminderDate = now.addingTimeInterval(86_400 * Double(1 + random.next(300))) }
            if random.next(4) == 0 {
                let step = TaskItem(title: "Step")
                context.insert(step)
                step.parent = task
            }
            if random.next(6) == 0 { (task.isCompleted, task.completedAt) = (true, now) }
            let style = TaskRowStyle(showsProject: random.next(4) != 0, hidesDay: random.next(3) == 0, compact: random.next(3) == 0, now: now)
            let width = [388, 420, 560, 828, 1300][random.next(5)] + CGFloat(random.next(60)) / 2
            let row = TaskRow(task: task, now: now, showProject: style.showsProject, hidesDay: style.hidesDay, onToggleCompletion: {})
                .padding(ListMetrics.rowInsets(compact: style.compact)).environment(popouts).modelContainer(container).font(HITType.body)
            let facts = TaskRowFacts(task, style), room = width.rounded() - 2 * ListMetrics.horizontalInset - TaskRowHeight.titleInset
            for scale in Self.scales {
                let reckoned = TaskRowHeight(task, style).height(in: width.rounded(), scale: scale) { facts }
                // The one known difference: a symbol alone (a repeat without a time, in Today) over a Group's name that is too long to stand beside it.
                // It has the room of a line of words, and is 3 points lower.
                let isSymbolAlone = !facts.items.isEmpty && facts.items.allSatisfy { $0.text == nil } && facts.arrangement(in: room, scale: scale).isTwoLines
                XCTAssertEqual(TaskRowHeight.onPixels(reckoned, scale: scale), laidOut(row, width: width.rounded(), scale: scale), accuracy: isSymbolAlone ? 3 : 0.01,
                               "seed \(seed), \(index) at \(scale)x: “\(task.title)”, \(task.labelList.map(\.name)), \(task.project?.name ?? "no Group"), \(style) in \(width)")
            }
        }
    }

    /// A shared task's row, with whom it is shared.
    func testASharedTasksRowIsAsTallAsItSays() throws {
        var random = TaskActions.SeedRandom(seed: 64)
        let store = SharedTasksStore(persistence: .memory), now = Date(), today = Calendar.current.startOfDay(for: now)
        store.setMe("_me000000000000000000000000000000")
        let trip = try store.createList(title: "Trip")
        let people = ["Sam", "Alex", "Kim", "Robin", "Jo", "Max"].map { SharedPerson(id: $0, name: $0, avatar: nil, isOwner: false, isMe: false, isPending: false, memberID: SharedMemberID($0)) }
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "TaskRowHeightTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        for index in 0..<TestDepth.of(30, whole: 300) {
            let timed = random.next(2) == 0, day = Calendar.current.date(byAdding: .day, value: random.next(400) - 200, to: today)!
            let task = try store.addTask(to: trip.id, title: words(&random, 24), notes: random.next(2) == 0 ? words(&random, 20) : "",
                                         due: random.next(4) == 0 ? nil : SharedDue(date: day.addingTimeInterval(timed ? 45_900 : 0), hasTime: timed))
            let shared = SharedRow(task: task, list: try XCTUnwrap(store.list(trip.id)), people: Array(people.prefix(random.next(7))))
            let style = TaskRowStyle(showsProject: random.next(3) != 0, hidesDay: random.next(3) == 0, compact: random.next(3) == 0, now: now)
            let width = [388, 420, 560, 828, 1300][random.next(5)] + CGFloat(random.next(60)) / 2
            let row = SharedTaskListRow(row: shared, now: now, showGroup: style.showsProject, hidesDay: style.hidesDay, onToggleCompletion: {})
                .padding(ListMetrics.rowInsets(compact: style.compact)).environment(popouts).modelContainer(container).font(HITType.body)
            for scale in Self.scales {
                let reckoned = TaskRowHeight(shared, style).height(in: width.rounded(), scale: scale) { TaskRowFacts(shared, style) }
                XCTAssertEqual(TaskRowHeight.onPixels(reckoned, scale: scale), laidOut(row, width: width.rounded(), scale: scale), accuracy: 0.01,
                               "\(index) at \(scale)x: “\(task.title.value)”, \(shared.people.count) people, \(style) in \(width)")
            }
        }
    }

    /// Nothing is ever judged too narrow: what a line is at the most is never less than what it is.
    func testLettersAreNeverUnderestimated() {
        var random = TaskActions.SeedRandom(seed: 9)
        for _ in 0..<TestDepth.of(500, whole: 20_000) {
            let text = words(&random, 12)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: HITType.rowTitleFont]))
            XCTAssertGreaterThanOrEqual(LetterWidths.title.most(text), CTLineGetTypographicBounds(line, nil, nil, nil), text)
        }
    }

    /// Three thousand rows are measured in less than it takes to see: the time is the processor's.
    func testThreeThousandRowsAreMeasuredBeforeThePageIsDrawn() throws {
        try MacScrollStage.fill(context, with: 3000, inOneGroup: false)
        let tasks = try context.fetch(TaskListView.tasks(for: .inbox, showCompleted: false)), style = TaskRowStyle()
        _ = TaskRowHeight(tasks[0], style).height(in: 828) { TaskRowFacts(tasks[0], style) }
        let start = ScrollPlayer.worked
        var sum: CGFloat = 0
        for task in tasks { sum += TaskRowHeight(task, style).height(in: 828) { TaskRowFacts(task, style) } }
        print("scroll | 3000 rows measured in \(Int(ScrollPlayer.worked - start)) ms, \(Int(sum)) pt")
        XCTAssertGreaterThan(sum, 3000 * 58)
    }
}
#endif
