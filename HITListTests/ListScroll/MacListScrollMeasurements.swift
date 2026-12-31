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
@MainActor
final class MacListScrollMeasurements: XCTestCase {
    private static func asked(_ name: String) -> [String]? {
        ProcessInfo.processInfo.environment["HITLIST_SCROLL_\(name)"]?.split(separator: ",").map(String.init)
    }

    private var pages: [MacScrollStage.Page] { Self.asked("PAGES")?.compactMap(MacScrollStage.Page.init) ?? MacScrollStage.Page.allCases }
    private var counts: [Int] { Self.asked("TASKS")?.compactMap(Int.init) ?? [600, 3000] }

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE_SCROLL"] == "1", "a measurement: TEST_RUNNER_HITLIST_MEASURE_SCROLL=1 runs it")
        continueAfterFailure = true
    }

    private func say(_ line: String) { print("scroll |", line) }

    private func each(_ work: (MacScrollStage, String) throws -> Void) throws {
        for page in pages {
            for count in counts {
                let stage = try MacScrollStage(page, tasks: count)
                defer { stage.close() }
                try autoreleasepool { try work(stage, "\(page.rawValue) \(count)") }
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

    /// AppKit's own live scroll, at the screen's own pace: how far apart the moments are at which the main thread has caught up, and what it
    /// worked for each. On a Mac with other work going on, read the work and not the gaps.
    func testLiveScroll() throws {
        try each { stage, name in
            for step in [40.0, 120] {
                let from = stage.look().offset - stage.scroll.contentInsets.top
                let beats = LiveScroll.run(stage.scroll, from: from, to: from + CGFloat(step) * 200, step: CGFloat(step))
                let gaps = zip(beats, beats.dropFirst()).map { ($1.time - $0.time) * 1000 }, works = beats.dropFirst().map(\.work)
                say(String(format: "%@ live %.0f pt a frame: %d beats of 400 | gap ms median / 99th / worst %.1f / %.1f / %.1f, over 12 ms %d, over 25 ms %d | work ms %.2f / %.2f / %.2f, over 8.3 ms %d, over 25 ms %d",
                           name, step, beats.count, gaps.at(0.5), gaps.at(0.99), gaps.max() ?? 0, gaps.count { $0 > 12 }, gaps.count { $0 > 25 },
                           works.at(0.5), works.at(0.99), works.max() ?? 0, works.count { $0 > 8.3 }, works.count { $0 > 25 }))
            }
        }
    }

    /// The content's length as the page opens and as it is once every row has been seen; and a flick that ends at the foot.
    func testWhereTheEndIs() throws {
        for page in pages {
            for count in counts {
                var stage = try MacScrollStage(page, tasks: count)
                let first = stage.look()
                let length = stage.seeAll()
                say("\(page.rawValue) \(count): \(Int(first.length)) pt long as it opens, \(Int(length)) once every row was seen, off by \(Int(first.length - length)); thumb \(first.thumb) then \(stage.look().thumb)")
                stage.close()

                stage = try MacScrollStage(page, tasks: count)
                stage.go(to: length - 9000)
                EventLoop.wait(0.3)
                let film = ScrollFilm(ScrollPlayer.flick(170, held: 10, loss: 0.012), on: stage, rest: 3)
                let end = film.looks.last!.length
                let over = film.looks.map { $0.beyond(length) }
                let beyond = over.enumerated().filter { $0.element > 1 }
                let lengths = Set(film.looks.map { Int($0.length) }).count, thumbs = film.looks.map(\.thumb)
                say("\(page.rawValue) \(count) to the foot: over the true end by \(Int(over.max() ?? 0)) pt at the most, for \(beyond.count) frames"
                    + " (\(beyond.first?.offset ?? 0)…\(beyond.last?.offset ?? 0) of \(film.frames.count)); \(lengths) lengths, the last \(Int(end)); thumb \(thumbs.min() ?? 0)…\(thumbs.max() ?? 0)"
                    + "; at rest \(Int(over.last ?? 0)) from the end")
                costs("\(page.rawValue) \(count) to the foot", film)
                stage.close()
            }
        }
    }

    /// What the page's list is made of, for whoever has to draw the same.
    func testWhatTheListIs() throws {
        let stage = try MacScrollStage(pages[0], tasks: 60)
        defer { stage.close() }
        let table = stage.table!, scroll = stage.scroll
        say("table \(Swift.type(of: table)) : \(String(describing: table.superclass)), delegate \(table.delegate.map { String(describing: Swift.type(of: $0)) } ?? "none")")
        say("automatic heights \(table.usesAutomaticRowHeights), rowHeight \(table.rowHeight), floats \(table.floatsGroupRows), style \(table.style.rawValue)/\(table.effectiveStyle.rawValue), spacing \(table.intercellSpacing), grid \(table.gridStyleMask.rawValue), highlight \(table.selectionHighlightStyle.rawValue)")
        say("scroll \(Swift.type(of: scroll)) insets \(scroll.contentInsets), automatic \(scroll.automaticallyAdjustsContentInsets), scroller \(scroll.scrollerStyle.rawValue), elasticity \(scroll.verticalScrollElasticity.rawValue), clip \(Swift.type(of: scroll.contentView)), responsive \(Swift.type(of: table).isCompatibleWithResponsiveScrolling) \(Swift.type(of: scroll).isCompatibleWithResponsiveScrolling)")
        func tree(_ view: NSView, _ depth: Int, _ limit: Int) {
            guard depth <= limit else { return }
            say(String(repeating: "  ", count: depth) + "\(Swift.type(of: view)) \(view.frame) layer \(view.layer.map { String(describing: Swift.type(of: $0)) } ?? "none") areas \(view.trackingAreas.count)")
            for child in view.subviews { tree(child, depth + 1, limit) }
        }
        for row in 0..<4 { if let view = table.rowView(atRow: row, makeIfNecessary: false) { say("row \(row) \(table.rect(ofRow: row))"); tree(view, 1, 6) } }
        if let last = table.rowView(atRow: table.numberOfRows - 1, makeIfNecessary: true) { say("last row"); tree(last, 1, 6) }
        var parent = scroll.superview, depth = 0
        while let view = parent, depth < 8 { say("in \(Swift.type(of: view)) \(view.frame)"); parent = view.superview; depth += 1 }
    }
}
#endif
