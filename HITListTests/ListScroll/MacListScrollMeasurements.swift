#if os(macOS)
import AppKit
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// How a list of the Mac scrolls, in numbers (round 45, brief 241). They prove nothing by themselves and take minutes, so they run when
/// asked: `TEST_RUNNER_HITLIST_MEASURE_SCROLL=1`, from a build with `SWIFT_OPTIMIZATION_LEVEL=-O` (`#if DEBUG` stays on, whose hooks open
/// the page and count the rows' bodies). What must hold is in `MacListScrollTests`.
///
/// `TEST_RUNNER_HITLIST_SCROLL_PAGES=inbox,today,group` and `…_SCROLL_TASKS=600,3000` choose; without them all of them.
/// `…_SCROLL_WITH=list,live,ink` measures the system's `List`, our table with live rows alone, and as it is (by itself: `ink`).
@MainActor
final class MacListScrollMeasurements: XCTestCase {
    private static func asked(_ name: String) -> [String]? {
        ProcessInfo.processInfo.environment["HITLIST_SCROLL_\(name)"]?.split(separator: ",").map(String.init)
    }

    private var pages: [MacScrollStage.Page] { Self.asked("PAGES")?.compactMap(MacScrollStage.Page.init) ?? MacScrollStage.Page.allCases }
    private var counts: [Int] { Self.asked("TASKS")?.compactMap(Int.init) ?? [600, 3000] }
    private enum Way: String { case list, live, ink }
    private var ways: [Way] { Self.asked("WITH")?.compactMap(Way.init) ?? [.ink] }

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE_SCROLL"] == "1", "a measurement: TEST_RUNNER_HITLIST_MEASURE_SCROLL=1 runs it")
        continueAfterFailure = true
    }

    private func say(_ line: String) { print("scroll |", line) }

    private func each(_ work: (MacScrollStage, String) throws -> Void) throws {
        defer { (TaskTableRecord.usesTheSystemsList, TaskTableRecord.isAlwaysLive) = (false, false) }
        for page in pages {
            for count in counts {
                for way in ways {
                    (TaskTableRecord.usesTheSystemsList, TaskTableRecord.isAlwaysLive) = (way == .list, way == .live)
                    let stage = try MacScrollStage(page, tasks: count)
                    defer { stage.close() }
                    try autoreleasepool { try work(stage, "\(way.rawValue) \(page.rawValue) \(count)") }
                }
            }
        }
    }

    /// Fast down and up again, one flick on the heels of the other, as somebody does who looks for something.
    static func hurry() -> [ScrollPlayer.Report] {
        var reports: [ScrollPlayer.Report] = []
        for (peak, times) in [(110.0, 4), (-110, 4), (170, 3), (-170, 3), (60, 2), (-60, 2)] {
            for _ in 0..<times { reports += ScrollPlayer.flick(peak, held: 7, glides: 26, loss: 0.02) }
        }
        return reports
    }

    private func costs(_ name: String, _ film: ScrollFilm) {
        func line(_ what: String, _ times: [Double]) -> String {
            String(format: "%@ %.2f / %.2f / %.2f", what, times.at(0.5), times.at(0.99), times.max() ?? 0)
        }
        let works = film.frames.map(\.work)
        let jumps = film.jumps.filter { abs($0) > 0.5 }
        say("\(name): \(film.frames.count) frames, \(Int(film.way)) pt | ms median / 99th / worst: " + line("frame", film.frames.map(\.frame)) + ", " + line("with its rest", works))
        let dear = works.enumerated().sorted { $0.element > $1.element }.prefix(8).map { index, work in
            String(format: "%d: %.1f (%d new, %d live)", index, work, film.looks[index + 1].rows.count { film.looks[index].rows[$0.key]?.view != $0.value.view }, film.looks[index + 1].bodies - film.looks[index].bodies)
        }
        say("\(name): the dearest frames \(dear.joined(separator: ", "))")
        say("\(name): over 8.3 ms \(works.count { $0 > 8.3 }), over 25 ms \(works.count { $0 > 25 }) | rows built \(film.built), bodies \(film.bodies), all work \(Int(works.reduce(0, +))) ms"
            + String(format: ", a row built %.2f ms", works.reduce(0, +) / Double(max(1, film.built)))
            + " | jumps \(jumps.count), worst \(jumps.map(abs).max() ?? 0), together \(jumps.reduce(0, +))")
    }

    func testWhatAFrameCosts() throws {
        try each { stage, name in
            // Off the top, so that up has somewhere to go.
            _ = ScrollPlayer(stage.scroll).play(ScrollPlayer.pull(60, frames: 40), rest: 0.3)
            costs("\(name) hurry", ScrollFilm(Self.hurry(), on: stage, rest: 0.5))
            costs("\(name) hurry again", ScrollFilm(Self.hurry(), on: stage, rest: 0.5))
            costs("\(name) even 12 pt", ScrollFilm(ScrollPlayer.pull(12, frames: 240) + ScrollPlayer.pull(-12, frames: 240), on: stage))
        }
    }

    /// Where the time of a frame goes: over rows that come and go, over the ones that stay, and in the dear ones alone.
    func testWhereTheTimeGoes() throws {
        try each { stage, name in
            _ = ScrollPlayer(stage.scroll).play(ScrollPlayer.pull(60, frames: 40), rest: 0.6)
            for (what, reports) in [("hurry", Self.hurry() + Self.hurry()), ("an inch down and up", (0..<60).flatMap { ScrollPlayer.pull($0 % 2 == 0 ? 3 : -3, frames: 12) })] {
                for line in MainThreadNotes.take(least: 0.02, below: "ScrollPlayer.(show", { _ = ScrollPlayer(stage.scroll).play(reports) }) { say("\(name) \(what) | \(line)") }
            }
            for (what, frames) in [("the first two frames", 0..<2), ("the next eight", 2..<10)] {
                for line in MainThreadNotes.take(least: 0.03, below: "ScrollPlayer.(show", {
                    for _ in 0..<12 {
                        var mark = MainThreadNotes.taken
                        _ = ScrollPlayer(stage.scroll).play(ScrollPlayer.flick(90, glides: 20), rest: 0.6) { index in
                            if !frames.contains(index) { MainThreadNotes.taken = mark }
                            mark = MainThreadNotes.taken
                        }
                        stage.go(to: 4000)
                        EventLoop.wait(0.4)
                    }
                }) { say("\(name) \(what) | \(line)") }
            }
            for line in MainThreadNotes.take(least: 0.015, below: "TaskTableController.(lookLater", {
                for turn in 0..<10 { stage.go(to: turn % 2 == 0 ? 9000 : 4000); EventLoop.wait(0.6) }
            }) { say("\(name) coming to rest | \(line)") }
            for line in MainThreadNotes.take(least: 0.03, below: "ScrollPlayer.(show", {
                for turn in 0..<8 { _ = ScrollPlayer(stage.scroll).play(ScrollPlayer.pull(turn % 2 == 0 ? 12 : -12, frames: 60), rest: 0.6) }
            }) { say("\(name) an even pace after a rest | \(line)") }
        }
    }

    /// The frames in which a list comes to rest with the mouse over it, those with a live row that is built, and the first of the scroll after
    /// it, in which those rows go again.
    func testWhatARestCosts() throws {
        defer { MadeUpMouse.leave() }
        try each { stage, name in
            MadeUpMouse.move(in: stage.window, to: stage.mouse)
            var rests: [Double] = [], starts: [[Double]] = [[], [], []]
            for turn in 0..<12 {
                let film = ScrollFilm(ScrollPlayer.flick(turn % 2 == 0 ? 90 : -90, glides: 30), on: stage, rest: 0.6)
                for (index, frame) in film.frames.enumerated() where film.looks[index + 1].bodies > film.looks[index].bodies { rests.append(frame.work) }
                starts[0] += film.frames[0..<1].map(\.work)
                starts[1] += film.frames[1..<4].map(\.work)
                starts[2] += film.frames[4..<12].map(\.work)
            }
            func line(_ times: [Double]) -> String { String(format: "%.2f / %.2f / %.2f of %d", times.at(0.5), times.at(0.99), times.max() ?? 0, times.count) }
            say("\(name) coming to rest, ms median / 99th / worst: \(line(rests)) | then the first frame of a scroll: \(line(starts[0])), the next 3: \(line(starts[1])), the next 8: \(line(starts[2]))")
        }
    }

    /// Whose layers are drawn anew while the list moves, and how often.
    func testWhatIsDrawn() throws {
        try XCTSkipIf(Self.drawn != nil, "once")
        let type: AnyClass = try XCTUnwrap(NSClassFromString("NSViewBackingLayer")), display = NSSelectorFromString("display")
        let method = try XCTUnwrap(class_getInstanceMethod(type, display))
        typealias Display = @convention(c) (CALayer, Selector) -> Void
        let old = unsafeBitCast(method_getImplementation(method), to: Display.self)
        Self.drawn = [:]
        let new: @convention(block) (CALayer) -> Void = { layer in
            MainActor.assumeIsolated { Self.drawn?[layer.delegate.map { String(describing: Swift.type(of: $0)).prefix(60).description } ?? "none", default: 0] += 1 }
            old(layer, display)
        }
        method_setImplementation(method, imp_implementationWithBlock(new))
        defer { method_setImplementation(method, unsafeBitCast(old, to: IMP.self)) }
        try each { stage, name in
            _ = ScrollPlayer(stage.scroll).play(ScrollPlayer.pull(60, frames: 40), rest: 0.6)
            for (what, reports) in [("hurry", Self.hurry()), ("an inch down and up", (0..<30).flatMap { ScrollPlayer.pull($0 % 2 == 0 ? 3 : -3, frames: 12) })] {
                Self.drawn = [:]
                TaskTableRecord.pictures = 0
                let frames = ScrollPlayer(stage.scroll).play(reports).count
                say("\(name) \(what), \(frames) frames: \(TaskTableRecord.pictures) pictures drawn")
                say("\(name) \(what), \(frames) frames: \((Self.drawn ?? [:]).sorted { $0.value > $1.value }.prefix(9).map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
                EventLoop.wait(0.6)
            }
        }
    }

    private static var drawn: [String: Int]?

    /// AppKit's own live scroll, at the screen's own pace: how far apart the moments are at which the main thread has caught up, and what it
    /// worked for each. On a Mac with other work going on, read the work and not the gaps.
    func testLiveScroll() throws {
        try each { stage, name in
            for step in [40.0, 120] {
                let from = stage.look().offset - stage.scroll.contentInsets.top
                let beats = LiveScroll.run(stage.scroll, from: from, to: from + CGFloat(step) * 200, step: CGFloat(step))
                let gaps = zip(beats, beats.dropFirst()).map { ($1.time - $0.time) * 1000 }, works = beats.dropFirst().map(\.work)
                let steps = zip(beats, beats.dropFirst()).reduce(0) { $0 + abs($1.1.offset - $1.0.offset) } / step
                say(String(format: "%@ live %.0f pt a frame: %d beats for %.0f steps | gap ms median / 99th / worst %.1f / %.1f / %.1f, over 12 ms %d, over 25 ms %d | work ms %.2f / %.2f / %.2f, over 8.3 ms %d, over 25 ms %d",
                           name, step, beats.count, steps, gaps.at(0.5), gaps.at(0.99), gaps.max() ?? 0, gaps.count { $0 > 12 }, gaps.count { $0 > 25 },
                           works.at(0.5), works.at(0.99), works.max() ?? 0, works.count { $0 > 8.3 }, works.count { $0 > 25 }))
            }
        }
    }

    /// The content's length as the page opens and as it is once every row has been seen; and a flick that ends at the foot.
    func testWhereTheEndIs() throws {
        var lengths: [String: CGFloat] = [:]
        try each { stage, name in
            let first = stage.look(), length = stage.seeAll()
            lengths[name] = length
            say("\(name): \(Int(first.length)) pt long as it opens, \(Int(length)) once every row was seen, off by \(Int(first.length - length)); thumb \(first.thumb) then \(stage.look().thumb)")
        }
        try each { stage, name in
            let length = lengths[name] ?? 0
            stage.go(to: length - 9000)
            EventLoop.wait(0.3)
            let film = ScrollFilm(ScrollPlayer.flick(170, held: 10, loss: 0.012), on: stage, rest: 3)
            let over = film.looks.map { $0.beyond(length) }, beyond = over.enumerated().filter { $0.element > 1 }
            let seen = Set(film.looks.map { Int($0.length) }), thumbs = film.looks.map(\.thumb)
            say("\(name) to the foot: over the true end by \(Int(over.max() ?? 0)) pt at the most, for \(beyond.count) frames"
                + " (\(beyond.first?.offset ?? 0)…\(beyond.last?.offset ?? 0) of \(film.frames.count)); \(seen.count) lengths, from \(seen.min() ?? 0) to \(seen.max() ?? 0); thumb \(thumbs.min() ?? 0)…\(thumbs.max() ?? 0)"
                + "; at rest \(Int(over.last ?? 0)) from the end")
            costs("\(name) to the foot", film)
        }
    }

    /// What else the app does on the main thread after a list was filled: the frames that are dear though the list has nothing to do in them.
    func testWhatElseTakesTime() throws {
        try each { stage, name in
            for line in MainThreadNotes.take(least: 0.04, { EventLoop.wait(12) }) { say("\(name) at rest | \(line)") }
        }
    }

    /// The window drawn narrower and wider, a step in every frame.
    func testWhatAResizeCosts() throws {
        try each { stage, name in
            stage.go(to: 3000)
            EventLoop.wait(0.5)
            var works: [Double] = []
            for step in 0..<60 {
                let start = ScrollPlayer.worked
                stage.window.setFrame(NSRect(origin: stage.window.frame.origin, size: NSSize(width: 1100 - 6 * CGFloat(step < 30 ? step : 60 - step), height: 860)), display: true)
                stage.window.contentView?.layoutSubtreeIfNeeded()
                stage.window.displayIfNeeded()
                CATransaction.flush()
                works.append(ScrollPlayer.worked - start)
                EventLoop.wait(0.004)
            }
            say(String(format: "%@ a step of a resize: %.2f / %.2f / %.2f ms", name, works.at(0.5), works.at(0.99), works.max() ?? 0))
        }
    }

    /// From the click in the sidebar until the page rests: what the main thread worked, and how long the first look at its rows took.
    func testWhatAPageCostsToOpen() throws {
        try each { stage, name in
            let here: SidebarItem = switch stage.page { case .inbox: .inbox; case .today: .today; case .group: .project(stage.group.id) }
            var works: [Double] = [], firsts: [Double] = []
            for _ in 0..<6 {
                ProbeDriver.shared.send(.open(.completed))
                EventLoop.wait(0.8)
                let start = ScrollPlayer.worked
                ProbeDriver.shared.send(.open(here))
                var first: Double?
                for _ in 0..<200 {
                    EventLoop.wait(0.004)
                    if first == nil, (stage.table?.numberOfRows ?? 0) > 50 { first = ScrollPlayer.worked - start }
                }
                works.append(ScrollPlayer.worked - start)
                firsts.append(first ?? 0)
            }
            say(String(format: "%@ opened: %.0f ms of work until its rows are there, %.0f until it rests (medians of 6)", name, firsts.at(0.5), works.at(0.5)))
        }
    }

    /// The pages as they are to be seen: at the top, on the way, at rest with the mouse on a row, and at the end.
    func testPictures() throws {
        defer { MadeUpMouse.leave() }
        try each { stage, name in
            @MainActor func keep(_ what: String) {
                guard let image = stage.picture(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
                let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
                attachment.name = "\(name), \(what)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            stage.go(to: 0)
            EventLoop.wait(0.4)
            keep("at the top")
            _ = ScrollPlayer(stage.scroll).play(ScrollPlayer.pull(60, frames: 40))
            keep("on the way")
            MadeUpMouse.move(in: stage.window, to: stage.mouse)
            EventLoop.wait(0.6)
            keep("with the mouse on a row")
            MadeUpMouse.leave()
            stage.go(to: 1e6)
            EventLoop.wait(0.4)
            keep("at the end")
        }
    }

    /// What the page's list is made of, for whoever has to draw the same.
    func testWhatTheListIs() throws { try each { stage, _ in describe(stage) } }

    private func describe(_ stage: MacScrollStage) {
        let table = stage.table!, scroll = stage.scroll
        say("table \(Swift.type(of: table)) : \(String(describing: table.superclass)), delegate \(table.delegate.map { String(describing: Swift.type(of: $0)) } ?? "none")")
        say("automatic heights \(table.usesAutomaticRowHeights), rowHeight \(table.rowHeight), floats \(table.floatsGroupRows), style \(table.style.rawValue)/\(table.effectiveStyle.rawValue), spacing \(table.intercellSpacing), focus ring \(table.focusRingType.rawValue)/\(scroll.focusRingType.rawValue), grid \(table.gridStyleMask.rawValue), highlight \(table.selectionHighlightStyle.rawValue)")
        say("scroll \(Swift.type(of: scroll)) insets \(scroll.contentInsets), automatic \(scroll.automaticallyAdjustsContentInsets), scroller \(scroll.scrollerStyle.rawValue), elasticity \(scroll.verticalScrollElasticity.rawValue) \(scroll.horizontalScrollElasticity.rawValue), clip \(Swift.type(of: scroll.contentView)), responsive \(Swift.type(of: table).isCompatibleWithResponsiveScrolling) \(Swift.type(of: scroll).isCompatibleWithResponsiveScrolling)")
        say("first row at \(table.rect(ofRow: 0)), last ends at \(table.rect(ofRow: table.numberOfRows - 1).maxY) of \(table.frame.height) in \(scroll.contentView.bounds)")
        func tree(_ view: NSView, _ depth: Int, _ limit: Int) {
            guard depth <= limit else { return }
            say(String(repeating: "  ", count: depth) + "\(Swift.type(of: view)) \(view.frame) layer \(view.layer.map { String(describing: Swift.type(of: $0)) } ?? "none") areas \(view.trackingAreas.count)")
            for child in view.subviews { tree(child, depth + 1, limit) }
        }
        for row in 0..<4 { if let view = table.rowView(atRow: row, makeIfNecessary: false) { say("row \(row) \(table.rect(ofRow: row))"); tree(view, 1, 6) } }
        if let last = table.rowView(atRow: table.numberOfRows - 1, makeIfNecessary: true) { say("last row"); tree(last, 1, 6) }
        var parent = scroll.superview, depth = 0
        while let view = parent, depth < 8 { say("in \(Swift.type(of: view)) \(view.frame)"); parent = view.superview; depth += 1 }

        // Its manners: swipes, menus, type select, drags, the first row's background.
        if let outline = table as? NSOutlineView, let item = outline.item(atRow: 1), let delegate = outline.delegate {
            typealias Actions = @convention(c) (AnyObject, Selector, NSTableView, Int, NSTableView.RowActionEdge) -> [NSTableViewRowAction]
            let ask = NSSelectorFromString("tableView:rowActionsForRow:edge:")
            for owner in [delegate as AnyObject, table] where owner.responds(to: ask) {
                let method = class_getMethodImplementation(object_getClass(owner), ask)
                for edge in [NSTableView.RowActionEdge.leading, .trailing] {
                    for action in unsafeBitCast(method, to: Actions.self)(owner, ask, table, 1, edge) {
                        say("swipe \(edge.rawValue): \(action.title) style \(action.style.rawValue) color \(String(describing: action.backgroundColor)) image \(action.image.map { "\($0.size) template \($0.isTemplate)" } ?? "none")")
                    }
                }
            }
            say("type select \(table.allowsTypeSelect): \(delegate.outlineView?(outline, typeSelectStringFor: outline.tableColumns.first, item: item) ?? "nothing")")
        }
        let first = table.rect(ofRow: 1), place = table.convert(NSPoint(x: first.minX + 300, y: first.minY + 15), to: nil)
        let press = NSEvent.mouseEvent(with: .rightMouseDown, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber,
                                       context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        var hit = stage.window.contentView?.superview?.hitTest(place), names: [String] = []
        while let view = hit, names.count < 12 {
            names.append("\(view.menu(for: press).map { "menu of \($0.items.map(\.title))" } ?? "none") by \(Swift.type(of: view))")
            if view === table { break }
            hit = view.superview
        }
        for name in names { say("under a right click: \(name.prefix(300))") }
        func floats(_ when: String) {
            var found: [String] = []
            for view in MacListPage.all(scroll) {
                if let row = view as? NSTableRowView, row.isFloating || row.superview !== table { found.append("row \(table.row(for: row)) floating \(row.isFloating) at \(row.convert(row.bounds, to: nil).minY) in \(Swift.type(of: row.superview!)) hidden \(row.isHiddenOrHasHiddenAncestor)") }
            }
            say("\(when): offset \(stage.look().offset), \(found.joined(separator: "; "))")
        }
        for (when, offset) in [("at the end", CGFloat(1e6)), ("back at the top", 0), ("in the middle", 1500), ("back at the top", 0)] {
            stage.go(to: offset)
            EventLoop.wait(0.4)
            floats(when)
        }
        stage.scroll.contentView.scroll(to: NSPoint(x: stage.scroll.contentView.bounds.minX, y: stage.scroll.contentView.bounds.minY + 1))
        EventLoop.wait(0.2)
        floats("a point down")
        var offset = NSPoint.zero
        let image = table.dragImageForRows(with: [2], tableColumns: table.tableColumns, event: press, offset: &offset)
        say("dragged: \(image.size) from \(offset)")
        if let data = image.tiffRepresentation {
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.tiff")
            attachment.name = "dragged \(Swift.type(of: table))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
#endif
