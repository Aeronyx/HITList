#if os(macOS)
import AppKit
import SwiftData
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// A row in ink is the live row, to the pixel (round 45, brief 241): the one becomes the other under the person's eyes each time a list
/// comes to rest.
@MainActor
final class TaskRowPictureTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var popouts: PopoutController!
    private static var kept: [ModelContainer] = []
    private var window: NSWindow!
    private var stage: NSView { window.contentView! }

    override func setUp() async throws {
        // On macOS 26 SwiftUI sets its letters half a point elsewhere, and every row is the live one (`TaskTableController.inkIs`).
        guard #available(macOS 27, *) else { throw XCTSkip("no row is ink on this macOS") }
        container = ModelContainerFactory.preview()
        popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "TaskRowPictureTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        window = NSWindow(contentRect: NSRect(x: -6000, y: 100, width: 1400, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let stage = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 400))
        stage.wantsLayer = true
        window.contentView = stage
        window.orderFrontRegardless()
    }

    override func tearDown() async throws {
        guard window != nil else { return } // skipped
        window.close()
        window = nil
        popouts = nil
        Self.kept.append(container)
    }

    private func pixels(_ view: NSView) throws -> CGImage {
        stage.addSubview(view)
        defer { view.removeFromSuperview() }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let size = view.bounds.size
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: Int(size.width * 2) * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor(Theme.background).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2))
        context.translateBy(x: 0, y: size.height * 2)
        context.scaleBy(x: 2, y: -2)
        try XCTUnwrap(view.layer).render(in: context)
        return try XCTUnwrap(context.makeImage())
    }

    private func keep(_ image: CGImage, _ name: String) {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The live row and its picture over each other; false where the picture is not to be had.
    @discardableResult
    private func check(_ task: TaskItem, _ style: TaskRowStyle, width: CGFloat, _ name: String, line: UInt = #line) throws -> Bool {
        let facts = TaskRowFacts(task, style)
        guard TaskRowPicture.draws(facts, in: width) else { return false }
        let height = TaskRowHeight(task, style).height(in: width) { facts }, frame = NSRect(x: 0, y: 0, width: width, height: height)
        let row = TaskRow(task: task, now: style.now, showProject: style.showsProject, hidesDay: style.hidesDay, onToggleCompletion: {})
            .padding(ListMetrics.rowInsets(compact: style.compact)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.showsTaskRowTools, true).environment(popouts).modelContainer(container).font(HITType.body).tint(Theme.accent)
        let host = NSHostingView(rootView: row), picture = TaskRowPicture(frame: frame)
        host.sizingOptions = []
        host.frame = frame
        picture.show(facts, compact: style.compact)
        let live = try pixels(host), ink = try pixels(picture)
        // Two layers round a letter's edge to a color each its own way, by 3 of 255 at the most. An emoji is a picture that is made smaller, a
        // hair differently each time.
        let (place, count, most) = PixelDifference.between(live, ink, least: task.title.contains("🎂") ? 9 : 3)
        if count > 0 {
            keep(live, "\(name) system")
            keep(ink, "\(name) ours")
        }
        XCTAssertEqual(count, 0, "\(name) “\(task.title)” in \(width): they differ in \(place), by up to \(most) of 255", line: line)
        return true
    }

    func testEveryKindOfRow() throws {
        let now = Date(), today = Calendar.current.startOfDay(for: now), home = Project(name: "Home", colorHex: "#4F8EF7"), balcony = Project(name: "Garden and balcony", colorHex: "#8FD694")
        let labels = [("errands", "#F2A65A"), ("phone", "#4FD1E8"), ("ten minutes", "#B07CF5")].map { TaskLabel(name: $0.0, colorHex: $0.1) }
        // A task that is hidden from Claude has a lock at the end of its title's line, and a color as dark as the page is drawn lighter.
        let suite = "TaskRowPictureTests.claude", defaults = try XCTUnwrap(UserDefaults(suiteName: suite)), settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        let hidden = HiddenFromClaude.shared, secret = TaskLabel(name: "private", colorHex: "#101418"), cellar = Project(name: "Cellar", colorHex: "#101418")
        (settings.isAllowed, settings.rule) = (true, ClaudeAccessRule(mode: .allExceptHidden))
        HiddenFromClaude.shared = HiddenFromClaude(settings: settings)
        defer {
            HiddenFromClaude.shared = hidden
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertTrue(HiddenFromClaude.shared.hides("private"))
        context.insert(secret)
        for model in [home, balcony, cellar] { context.insert(model) }
        for model in labels { context.insert(model) }
        func day(_ days: Int, _ hours: Double = 0) -> Date { Calendar.current.date(byAdding: .day, value: days, to: today)!.addingTimeInterval(hours * 3600) }
        func make(_ title: String, _ change: (TaskItem) -> Void = { _ in }) -> TaskItem {
            let task = TaskItem(title: title)
            context.insert(task)
            change(task)
            return task
        }
        let long = "Order a new filter for the coffee machine and ask when they can come to look at the kitchen window, then write to school about the trip"
        var tasks: [(String, TaskItem)] = [
            ("bare", make("Water the plants")),
            ("overdue", make("Call the plumber") { $0.dueDate = day(-3); $0.project = home; $0.priority = 1 }),
            ("today at a time", make("AVAST To We Yo.") { $0.dueDate = day(0, 23.75); $0.hasDueTime = true; $0.priority = 2; $0.labels = [labels[0]] }),
            ("tomorrow, repeating", make("Read chapter two") { $0.dueDate = day(1); $0.recurrenceRule = .weekly; $0.priority = 3; $0.project = balcony }),
            ("another year", make("Renew the passport") { $0.dueDate = day(500); $0.project = home; $0.labels = labels }),
            ("a description", make("Pack the bag") { $0.notes = "**Towels**, and what else is on the list\nsecond line"; $0.dueDate = day(4) }),
            ("a description cut at its end", make("Sort the letters") { $0.notes = long + " " + long; $0.project = home }),
            ("two lines", make(long) { $0.dueDate = day(0); $0.project = home; $0.notes = "A note" }),
            ("many lines", make(long + " " + long) { $0.dueDate = day(2, 9.5); $0.hasDueTime = true; $0.labels = labels; $0.project = balcony }),
            ("a reminder", make("Send the receipt") { $0.reminderDate = now.addingTimeInterval(30 * 3600); $0.dueDate = day(1) }),
            ("other scripts", make("日本語のテキスト Привет naïve café 🎂 👩‍👩‍👧‍👦 “words” … 👍🏽") { $0.project = home }),
            ("hidden from Claude", make("Write the letter") { $0.labels = [secret]; $0.dueDate = day(0) }),
            ("hidden, among others", make("Write another letter") { $0.labels = labels + [secret]; $0.dueDate = day(0, 9.25); $0.hasDueTime = true; $0.project = cellar }),
            ("hidden, nothing else", make("Write to the landlord") { $0.labels = [secret] }),
            ("hidden, many lines", make(long + " " + long) { $0.labels = [secret]; $0.project = balcony; $0.notes = "A note" }),
            ("hidden, done", make("Write the last letter") { $0.labels = [secret]; $0.project = home; $0.isCompleted = true; $0.completedAt = now }),
            ("done", make("Buy stamps") { $0.isCompleted = true; $0.completedAt = now; $0.dueDate = day(-1); $0.project = home; $0.priority = 1 }),
            ("done, two lines", make(long) { $0.isCompleted = true; $0.completedAt = now; $0.labels = [labels[1]]; $0.notes = "A note" }),
        ]
        let parent = make("Clean the balcony") { $0.project = balcony }
        for step in 0..<5 {
            let part = make("Step \(step)") { $0.isCompleted = step < 2 }
            part.parent = parent
        }
        tasks.append(("a checklist", parent))
        tasks.append(("a switch", try Flipboard.createSwitch(title: "Floss", rule: .daily, in: context)))
        try context.save()
        var drawn = 0
        for (name, task) in tasks {
            for style in [TaskRowStyle(now: now), TaskRowStyle(showsProject: false, hidesDay: true, compact: true, now: now)] {
                for width in [828.0, 611.5, 392] where try check(task, style, width: width, "\(name)\(style.compact ? ", compact" : "") \(Int(width))") { drawn += 1 }
            }
        }
        XCTAssertGreaterThan(drawn, tasks.count * 5, "nearly every row can be had in ink")
    }

    func testRowsByChance() throws {
        try MacScrollStage.fill(context, with: TestDepth.of(40, whole: 600), inOneGroup: false)
        var random = TaskActions.SeedRandom(seed: 77), drawn = 0
        let tasks = try context.fetch(TaskListView.tasks(for: .inbox, showCompleted: false))
        for (index, task) in tasks.enumerated() {
            let style = TaskRowStyle(showsProject: random.next(4) != 0, hidesDay: random.next(3) == 0, compact: random.next(3) == 0, now: Date())
            if try check(task, style, width: 388 + CGFloat(random.next(1600)) / 2, "chance \(index)") { drawn += 1 }
        }
        XCTAssertGreaterThan(drawn, tasks.count * 9 / 10)
    }

    /// Every theme's own letters, circles and dots.
    func testInEveryTheme() throws {
        let theme = ThemeStore.shared.palette
        defer { ThemeStore.shared.select(theme, persist: false) }
        let task = TaskItem(title: "Water the plants", notes: "A note", priority: 4, dueDate: Date())
        context.insert(task)
        for palette in TestDepth.of([ThemePalette.slate, .mocha], whole: ThemePalette.all) {
            ThemeStore.shared.select(palette, persist: false)
            try check(task, TaskRowStyle(), width: 700, palette.name)
        }
    }

    /// What a picture costs beside the row it stands for, in the processor's time.
    func testWhatAPictureCosts() throws {
        try MacScrollStage.fill(context, with: 120, inOneGroup: false)
        let tasks = try context.fetch(TaskListView.tasks(for: .inbox, showCompleted: false)), style = TaskRowStyle()
        let picture = TaskRowPicture(frame: NSRect(x: 0, y: 0, width: 828, height: 60))
        stage.addSubview(picture)
        var times: [Double] = []
        for task in tasks {
            let start = ScrollPlayer.worked
            let facts = TaskRowFacts(task, style)
            picture.frame.size.height = TaskRowHeight(task, style).height(in: 828) { facts }
            picture.show(facts, compact: false)
            window.displayIfNeeded()
            CATransaction.flush()
            times.append(ScrollPlayer.worked - start)
        }
        print(String(format: "scroll | a row in ink costs %.2f ms (median), %.2f (99th), %.2f (worst)", times.at(0.5), times.at(0.99), times.max() ?? 0))
        XCTAssertLessThan(times.at(0.5), 3)
    }
}
#endif
