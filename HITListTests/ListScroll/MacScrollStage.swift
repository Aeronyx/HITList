#if os(macOS)
import AppKit
import SwiftData
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// The whole Mac app on one long list, in a window no screen shows, for measuring how it scrolls (round 45, brief 241). What is read of
/// the list is read without asking it for anything: a question like `rect(ofRow:)` can make a table measure a row.
@MainActor
final class MacScrollStage {
    enum Page: String, CaseIterable { case inbox, today, group }

    let container: ModelContainer
    let window: NSWindow
    let page: Page
    /// The Group whose list `Page.group` is.
    let group: Project
    private static var kept: [ModelContainer] = []
    /// About what the app has on a MacBook's screen beside its sidebar.
    static let size = NSSize(width: 1100, height: 860)

    init(_ page: Page, tasks count: Int, size: NSSize = MacScrollStage.size, at origin: NSPoint = NSPoint(x: -6000, y: 100)) throws {
        self.page = page
        PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "MacScrollStage") ?? .standard, forgets: true)
        TaskTableRecord.corrections = []
        container = ModelContainerFactory.preview()
        let context = container.mainContext
        group = try Self.fill(context, with: count, inOneGroup: page == .group)
        let host = NSHostingController(rootView: ContentView().preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body).modelContainer(container))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        window.contentViewController = host
        window.setFrame(NSRect(origin: origin, size: size), display: true)
        window.orderFrontRegardless()
        EventLoop.wait(1)
        let item: SidebarItem = switch page { case .inbox: .inbox; case .today: .today; case .group: .project(group.id) }
        ProbeDriver.shared.send(.open(item))
        EventLoop.wait(0.5)
        for _ in 0..<200 where (table?.numberOfRows ?? 0) < count { EventLoop.wait(0.05) }
        EventLoop.wait(1)
        XCTAssertGreaterThanOrEqual(table?.numberOfRows ?? 0, count, "the page has its rows")
    }

    func close() {
        window.contentViewController = nil
        window.orderOut(nil)
        window.close()
        Self.kept.append(container)
        EventLoop.wait(0.1)
    }

    // MARK: What is on the page

    /// `count` open tasks as a real list has them: titles of one line, of two and of three, a description under every third, a date, a
    /// time, a repeat, labels, a Group, a checklist here and there. The same each time.
    @discardableResult
    static func fill(_ context: ModelContext, with count: Int, inOneGroup: Bool, now: Date = Date()) throws -> Project {
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        var random = TaskActions.SeedRandom(seed: UInt64(count))
        let words = ("water the plants call about kitchen window order new filter for coffee machine and ask when they can come read chapter two of "
            + "book on gardens before Sunday pack bag with towels sort old letters by year write to school about trip find receipt send it").split(separator: " ").map(String.init)
        func sentence(_ letters: Int) -> String {
            var text = ""
            while text.count < letters { text += (text.isEmpty ? "" : " ") + words[random.next(words.count)] }
            return text.prefix(1).uppercased() + text.dropFirst()
        }
        let colors = ["#4F8EF7", "#F2A65A", "#8FD694", "#B07CF5", "#E8556D", "#4FD1E8"]
        let groups = ["Home", "Work", "Garden and balcony", "Errands", "Reading", "Trips"].enumerated().map {
            Project(name: $0.element, colorHex: colors[$0.offset], sortOrder: $0.offset)
        }
        let labels = ["errands", "phone", "ten minutes", "waiting"].enumerated().map { TaskLabel(name: $0.element, colorHex: colors[$0.offset]) }
        for model in groups { context.insert(model) }
        for model in labels { context.insert(model) }
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        for index in 0..<count {
            let long = random.next(100)
            let title = sentence(long < 66 ? 8 + random.next(50) : long < 92 ? 120 + random.next(60) : 230 + random.next(60))
            let isTimed = random.next(3) == 0
            let day = calendar.date(byAdding: .day, value: random.next(100) < 35 ? -1 - random.next(60) : 0, to: today) ?? today
            let due = isTimed ? calendar.date(bySettingHour: 7 + random.next(13), minute: 15 * random.next(4), second: 0, of: day) : day
            let task = TaskItem(title: title, notes: random.next(3) == 0 ? sentence(20 + random.next(120)) : "", priority: 1 + random.next(4),
                                dueDate: due, hasDueTime: isTimed, project: inOneGroup ? groups[0] : groups[random.next(groups.count)],
                                labels: (0..<max(0, random.next(5) - 2)).map { labels[$0] },
                                recurrence: random.next(10) == 0 ? .weekly : nil)
            task.createdAt = now.addingTimeInterval(-Double(index) * 60)
            context.insert(task)
            guard random.next(20) == 0 else { continue }
            for step in 0..<3 {
                let part = TaskItem(title: "Step \(step + 1)", project: task.project)
                part.sortOrder = step
                context.insert(part)
                part.parent = task
            }
        }
        try context.save()
        return groups[0]
    }

    // MARK: The list

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// The page's list: the widest in the window (the other is the sidebar's).
    var table: NSTableView? {
        window.contentView.map { views(NSTableView.self, in: $0) }?.filter { $0.enclosingScrollView != nil }.max { $0.bounds.width < $1.bounds.width }
    }
    var scroll: NSScrollView { table!.enclosingScrollView! }

    /// Over the list, a little right of its titles' beginning: where a mouse rests.
    var mouse: NSPoint { scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil) }

    /// The list at one moment: what is on the screen now.
    struct Look {
        /// How far down the list is.
        let offset: CGFloat
        /// How long its content is.
        let length: CGFloat
        let height: CGFloat
        /// Where each row that stands begins, from the top of what is seen, and the view it has. Without the headers, one of which floats.
        let rows: [Int: (y: CGFloat, view: ObjectIdentifier)]
        /// How many rows' bodies have run so far.
        let bodies: Int
        /// The thumb's part of the scroller.
        let thumb: CGFloat

        /// How far below its end the list is.
        func beyond(_ end: CGFloat) -> CGFloat { offset + height - end }
    }

    func look() -> Look {
        let table = table!, scroll = table.enclosingScrollView!, clip = scroll.contentView
        var rows: [Int: (y: CGFloat, view: ObjectIdentifier)] = [:]
        table.enumerateAvailableRowViews { view, row in
            if !view.isHidden, !view.isGroupRowStyle { rows[row] = (view.frame.minY - clip.bounds.minY, ObjectIdentifier(view)) }
        }
        return Look(offset: clip.bounds.minY + scroll.contentInsets.top, length: table.frame.height + scroll.contentInsets.top + scroll.contentInsets.bottom,
                    height: clip.bounds.height, rows: rows, bodies: TaskRowToolChoice.asked, thumb: scroll.verticalScroller?.knobProportion ?? 0)
    }

    /// The first row whose top is in sight, and how far down it is.
    var first: (row: Int, y: CGFloat)? {
        let look = look(), top = scroll.contentInsets.top
        return look.rows.filter { $0.value.y >= top - 0.5 }.min { $0.value.y < $1.value.y }.map { ($0.key, $0.value.y) }
    }

    func picture() -> CGImage? { MacListPage.picture(of: window) }

    /// Goes there at once, as nobody's fingers do, and never past an end.
    func go(to offset: CGFloat) {
        let clip = scroll.contentView
        var there = clip.bounds
        there.origin.y = offset - scroll.contentInsets.top
        clip.scroll(to: clip.constrainBoundsRect(there).origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// Brings every row on the screen once, from the top to the end, and says how long the content is after that.
    func seeAll() -> CGFloat {
        go(to: 0)
        EventLoop.wait(0.05)
        var offset: CGFloat = 0
        while true {
            let now = look()
            offset += now.height * 0.8
            go(to: offset)
            window.contentView?.layoutSubtreeIfNeeded()
            EventLoop.wait(0.01)
            // A list that grows as its rows are seen has another end by now.
            guard offset + now.height < look().length else { break }
        }
        EventLoop.wait(0.3)
        return look().length
    }
}

/// A run of fingers over a list, frame by frame.
@MainActor
struct ScrollFilm {
    let frames: [ScrollPlayer.Frame]
    /// Before the first frame, and after each.
    let looks: [MacScrollStage.Look]

    init(_ reports: [ScrollPlayer.Report], on stage: MacScrollStage, rest: TimeInterval = 0, mouse: Bool = true) {
        var looks = [stage.look()]
        let hover = mouse ? MouseOverTheList(stage) : nil
        frames = ScrollPlayer(stage.scroll).play(reports, rest: rest) { _ in
            looks.append(stage.look())
            hover?.follow()
        }
        self.looks = looks
    }

    /// How far each frame moved what was on the screen, beyond what its report asked; none where the list was at one of its ends or no
    /// row was on the screen before and after.
    var jumps: [CGFloat] {
        frames.indices.map { index in
            let before = looks[index], after = looks[index + 1]
            guard before.offset > 200, before.beyond(before.length) < -200, after.beyond(after.length) < 0,
                  let row = before.rows.keys.filter({ after.rows[$0] != nil }).min(by: { abs(before.rows[$0]!.y) < abs(before.rows[$1]!.y) }) else { return 0 }
            return before.rows[row]!.y - after.rows[row]!.y - frames[index].asked
        }
    }

    /// How many rows got a view they did not have, for all of the run.
    var built: Int {
        zip(looks, looks.dropFirst()).reduce(0) { sum, pair in
            sum + pair.1.rows.count { row, now in pair.0.rows[row]?.view != now.view }
        }
    }

    var bodies: Int { (looks.last?.bodies ?? 0) - (looks.first?.bodies ?? 0) }
    var way: CGFloat { frames.reduce(0) { $0 + abs($1.asked) } }
}

/// The mouse as it lies over a list that two fingers scroll: it does not move, the rows go by under it.
@MainActor
final class MouseOverTheList {
    private let stage: MacScrollStage
    private weak var under: NSView?

    init(_ stage: MacScrollStage) { self.stage = stage }

    /// Tells the row that is under it now, and the one that was, as AppKit does.
    func follow() {
        guard let table = stage.table else { return }
        let row = table.row(at: table.convert(stage.mouse, from: nil))
        let view = row < 0 ? nil : table.rowView(atRow: row, makeIfNecessary: false)
        guard view !== under else { return }
        tell(under, .mouseExited)
        under = view
        tell(view, .mouseEntered)
    }

    private func tell(_ row: NSView?, _ what: NSEvent.EventType) {
        guard let row, row.window != nil else { return }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        for view in all(row) {
            for area in view.trackingAreas where area.owner === view && area.options.contains(.mouseEnteredAndExited) {
                guard let event = NSEvent.enterExitEvent(with: what, location: stage.mouse, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0,
                                                         trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil) else { continue }
                what == .mouseEntered ? view.mouseEntered(with: event) : view.mouseExited(with: event)
            }
        }
    }
}
#endif
