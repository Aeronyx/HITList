import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
@testable import HITList

/// Third reading of brief 219 (round 41), of its second mends alone. Two fingers here are what a trackpad tells: put down
/// (`mayBegin`), then how far they went every 8 ms, then their glide, delivered through the app's own queue as time goes by,
/// also while a list follows them in a loop of its own.
@MainActor
final class Rev219Trackpad {
    struct Report {
        var dx: Int32 = 0
        var dy: Int32 = 0
        /// 1 began, 2 changed, 4 ended, 128 may begin.
        var phase: Int64 = 0
        /// 1 begin, 2 continue, 3 end.
        var momentum: Int64 = 0
        var after: TimeInterval = 0.008
    }

    /// Two fingers put down on the trackpad, before they move.
    static let resting = Report(phase: 128, after: 0.05)

    /// A gesture's reports: the first is its beginning; `pause` is how long the fingers stood still before they lifted.
    static func gesture(_ steps: [(Int32, Int32)], pause: TimeInterval = 0.008, glide: [(Int32, Int32)] = []) -> [Report] {
        var reports = steps.enumerated().map { Report(dx: $1.0, dy: $1.1, phase: $0 == 0 ? 1 : 2) }
        reports.append(Report(phase: 4, after: pause))
        reports += glide.enumerated().map { Report(dx: $1.0, dy: $1.1, momentum: $0 == 0 ? 1 : 2, after: 0.012) }
        if !glide.isEmpty { reports.append(Report(momentum: 3, after: 0.012)) }
        return reports
    }

    /// Off to the side, as one sends a notification away.
    static let swipe = gesture([(3, 0), (9, 0), (18, 1), (24, 1), (24, 0), (22, 0), (18, 0)], glide: [(16, 0), (12, 0), (8, 0), (5, 0), (2, 0)])

    /// Too short to send it away: it comes back.
    static let shortSwipe = gesture([(2, 0), (4, 0), (3, 0)], pause: 0.15)

    /// Up the list, from rest.
    static let flick = gesture([(0, -1), (0, -1), (0, -2), (0, -5), (0, -10), (0, -16), (0, -18), (0, -18), (0, -16)],
                               glide: [(0, -15), (0, -13), (0, -11), (0, -9), (0, -7), (0, -5), (0, -3), (0, -2), (0, -1)])

    private static func event(_ window: NSWindow, _ point: NSPoint, _ report: Report, at time: TimeInterval) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: report.dy, wheel2: report.dx, wheel3: 0)!
        let screen = window.convertPoint(toScreen: point)
        cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
        cg.timestamp = CGEventTimestamp(time * 1_000_000_000)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: report.phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: report.momentum)
        cg.setIntegerValueField(CGEventField(rawValue: 51)!, value: Int64(window.windowNumber))
        typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") {
            unsafeBitCast(symbol, to: SetWindowLocation.self)(cg, CGPoint(x: point.x, y: window.frame.height - point.y))
        }
        return NSEvent(cgEvent: cg)!
    }

    /// When the event being handled now was sent.
    private static var handlingSince: TimeInterval?
    /// How many reports are still to be sent.
    private static var toCome = 0
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Plays them and gives back the longest that one event kept the app from the next. An app that is still held a second and
    /// a half after the last of them is let go by a gesture's end. `atOnce`: all in the queue together, which is how a list in a
    /// test follows a whole gesture (it takes the events after the first from the queue itself, and waits for none). `busyAfter`:
    /// the app is held by something else for 0.7 s, that long after the beginning.
    @discardableResult
    static func play(_ reports: [Report], at point: NSPoint, in window: NSWindow, atOnce: Bool = false, rest: TimeInterval = 0.4,
                     busyAfter: TimeInterval? = nil) -> TimeInterval {
        if let busyAfter {
            let hold = Timer(fire: Date().addingTimeInterval(busyAfter), interval: 0, repeats: false) { _ in Thread.sleep(forTimeInterval: 0.7) }
            RunLoop.main.add(hold, forMode: .common)
        }
        toCome = 0
        var time = now + 0.01
        for report in reports {
            time += report.after
            nonisolated(unsafe) let event = event(window, point, report, at: time)
            if atOnce {
                NSApp.postEvent(event, atStart: false)
                continue
            }
            toCome += 1
            let timer = Timer(fire: Date().addingTimeInterval(time - now), interval: 0, repeats: false) { _ in
                MainActor.assumeIsolated {
                    toCome -= 1
                    NSApp.postEvent(event, atStart: false)
                }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        nonisolated(unsafe) let end = event(window, point, Report(phase: 4), at: time + 1.5)
        let release = Timer(fire: Date().addingTimeInterval(time + 1.5 - now), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { if let since = handlingSince, now - since > 1 { NSApp.postEvent(end, atStart: false) } }
        }
        RunLoop.main.add(release, forMode: .common)
        var longest: TimeInterval = 0
        EventLoop.turn(rest, once: { toCome == 0 }) { event in
            let since = now
            handlingSince = since
            NSApp.sendEvent(event)
            handlingSince = nil
            longest = max(longest, now - since)
        }
        release.invalidate()
        return longest
    }
}

/// The toasts' own swipe over a list.
@MainActor
final class Rev219TrackpadTests: XCTestCase {
    private typealias Trackpad = Rev219Trackpad
    private typealias Report = Rev219Trackpad.Report
    private let resting = Rev219Trackpad.resting, swipe = Rev219Trackpad.swipe, shortSwipe = Rev219Trackpad.shortSwipe, flick = Rev219Trackpad.flick

    @discardableResult
    private func play(_ reports: [Report], at point: NSPoint, in window: NSWindow, atOnce: Bool = false, rest: TimeInterval = 0.4,
                      busyAfter: TimeInterval? = nil) -> TimeInterval {
        Trackpad.play(reports, at: point, in: window, atOnce: atOnce, rest: rest, busyAfter: busyAfter)
    }

    private func spin(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    @Observable final class Model {
        var message: String?
        var dismissed = 0
    }

    private struct ListProbe: View {
        let model: Model
        var body: some View {
            List(0..<200, id: \.self) { Text("Row \($0)") }
                .completionToast(model.message, onUndo: { model.message = nil },
                                 onDismiss: { model.dismissed += 1; withAnimation(HITMotion.exit) { model.message = nil } })
        }
    }

    /// A list longer than its window, with a toast's place over its corner.
    private func list(_ body: (Model, NSWindow, NSScrollView) throws -> Void) throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ListProbe(model: model).environment(popouts).frame(width: 640, height: 420))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        window.contentView = host
        window.orderFront(nil)
        defer { window.contentView = nil; spin(0.05); window.orderOut(nil); window.close() }
        spin(0.4)
        func scrollView(in view: NSView) -> NSScrollView? {
            if let found = view as? NSScrollView { return found }
            for child in view.subviews { if let found = scrollView(in: child) { return found } }
            return nil
        }
        try body(model, window, try XCTUnwrap(scrollView(in: host)))
    }

    /// Over the toast, and over the list's rows beside it.
    private let toast = NSPoint(x: 540, y: 40), rows = NSPoint(x: 200, y: 250)

    private func show(_ message: String, _ model: Model) {
        model.message = message
        spin(0.6)
    }

    /// "On the Mac two fingers sideways on the trackpad, as macOS's own notifications go": whether or not the fingers lay on the
    /// trackpad a moment before they moved, which it tells first.
    func testFingersThatRestedFirstSendTheToastAwayToo() throws {
        try list { model, window, _ in
            for (reports, how) in [(swipe, "at once"), ([resting] + swipe, "fingers put down first")] {
                model.dismissed = 0
                show("Completed ‘One’", model)
                play(reports, at: toast, in: window)
                XCTAssertEqual(model.dismissed, 1, how)
                model.message = nil
                spin(0.4)
            }
        }
    }

    /// The app held by something else for 0.7 s before the swipe reaches it, and at three places in the middle of it: the toast
    /// goes all the same.
    func testASwipeWhileTheAppIsBusySendsTheToastAway() throws {
        try list { model, window, _ in
            for after in TestDepth.of([0, 0.06], whole: [0, 0.03, 0.06, 0.1]) {
                model.dismissed = 0
                show("Completed ‘One’", model)
                play(swipe, at: toast, in: window, busyAfter: after)
                XCTAssertEqual(model.dismissed, 1, "busy after \(after) s")
                model.message = nil
                spin(0.4)
            }
        }
    }

    /// A swipe that was too short, then a proper one: the second sends it away.
    func testTheSecondSwipeSendsAwayWhatAShortOneDidNot() throws {
        try list { model, window, _ in
            for (reports, how) in [(swipe, "at once"), ([resting] + swipe, "fingers put down first")] {
                model.dismissed = 0
                show("Completed ‘One’", model)
                play(shortSwipe, at: toast, in: window)
                XCTAssertEqual(model.dismissed, 0, "too short")
                play(reports, at: toast, in: window)
                XCTAssertEqual(model.dismissed, 1, "the second swipe, \(how)")
                model.message = nil
                spin(0.4)
            }
        }
    }

    /// A swipe that was too short, then one click of a mouse's wheel, over the toast and beside it: the list takes the click, and
    /// the app goes on.
    func testAWheelsClickAfterAShortSwipeIsOneClick() throws {
        try list { model, window, scroll in
            @MainActor func click(at point: NSPoint) -> (moved: CGFloat, held: TimeInterval) {
                let start = scroll.contentView.bounds.origin.y
                let held = play([Report(dy: -20)], at: point, in: window, rest: 0.5)
                return (scroll.contentView.bounds.origin.y - start, held)
            }
            let plain = click(at: rows)
            XCTAssertGreaterThan(plain.moved, 10, "the harness scrolls the list")
            for point in [rows, toast] {
                show("Completed ‘One’", model)
                play(shortSwipe, at: toast, in: window)
                XCTAssertEqual(model.dismissed, 0, "too short")
                let after = click(at: point)
                XCTAssertEqual(after.moved, plain.moved, accuracy: 1, "\(point): the click moved the list")
                // A list that waits for more is let go after a second and a half; a busy Mac alone can take half a second.
                XCTAssertLessThan(after.held, 1.2, "\(point): the app heard nothing else for \(after.held) s")
                model.message = nil
                spin(0.4)
            }
        }
    }

    /// A swipe that was too short, then three scrolls up the list's rows, the fingers put down first each time: every one moves
    /// the list.
    func testEveryScrollAfterAShortSwipeMovesTheList() throws {
        try list { model, window, scroll in
            @MainActor func moved() -> CGFloat {
                let start = scroll.contentView.bounds.origin.y
                play([resting] + flick, at: rows, in: window, atOnce: true, rest: 0.8)
                return scroll.contentView.bounds.origin.y - start
            }
            let usual = moved()
            XCTAssertGreaterThan(usual, 80, "the harness scrolls the list")
            show("Completed ‘One’", model)
            play(shortSwipe, at: toast, in: window)
            XCTAssertEqual(model.dismissed, 0, "too short")
            for number in 1...3 { XCTAssertEqual(moved(), usual, accuracy: 2, "scroll \(number)") }
        }
    }

    /// Up the list with the pointer over the toast, glide and all: what the list does with no toast there, also when the fingers
    /// were put down first.
    ///
    /// A gesture that is in the queue all at once goes as far as the fingers did (87 points), or, always on macOS 26 and now and then on 27,
    /// with its glide (66 more): either is the list following it.
    func testAFlickOverTheToastIsWhatItIsWithoutOne() throws {
        try list { model, window, scroll in
            @MainActor func moved(_ reports: [Report]) -> CGFloat {
                let start = scroll.contentView.bounds.origin.y
                play(reports, at: toast, in: window, atOnce: true, rest: 0.8)
                return scroll.contentView.bounds.origin.y - start
            }
            let fingers = CGFloat(-flick.filter { $0.momentum == 0 }.reduce(0) { $0 + $1.dy }), glide = CGFloat(-flick.filter { $0.momentum != 0 }.reduce(0) { $0 + $1.dy })
            func follows(_ way: CGFloat) -> Bool { abs(way - fingers) <= 2 || abs(way - fingers - glide) <= 2 }
            for (reports, how) in [(flick, "at once"), ([resting] + flick, "fingers put down first")] {
                let usual = moved(reports)
                XCTAssertTrue(follows(usual), "the harness scrolls the list: \(usual)")
                show("Completed ‘One’", model)
                let way = moved(reports)
                XCTAssertTrue(follows(way), "\(how): \(way), and \(usual) with no toast there")
                XCTAssertNotNil(model.message, "and the toast stays")
                model.message = nil
                spin(0.4)
            }
        }
    }
}

/// The new task's toast and the Mac's inline card (`keepsClear`), in the whole app's window (`ContentView`), and on Upcoming's
/// board.
@MainActor
final class Rev219StandsClearTests: XCTestCase {
    private var container: ModelContainer!
    private var window: NSWindow!
    private var popouts: PopoutController!
    private static var kept: [ModelContainer] = []
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        try context.save()
        // Today opens at its top, not where another test has left it: at the foot there is nowhere for a scroll to go.
        PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "Rev219") ?? .standard, forgets: true)
    }

    override func tearDown() async throws {
        popouts?.closeAll()
        window?.contentViewController = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        popouts = nil
        Self.kept.append(container)
        container = nil
    }

    private func spin(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    /// Today's list of `count` tasks in the whole app; a toast stays until it is sent away.
    private func open(tasks count: Int, size: NSSize = NSSize(width: 1000, height: 640)) throws {
        let today = Calendar.current.startOfDay(for: Date())
        for index in 0..<count {
            let task = TaskItem(title: "Task \(index)")
            task.dueDate = today
            context.insert(task)
        }
        try context.save()
        let host = NSHostingController(rootView: ContentView().preferredColorScheme(.dark).tint(Theme.accent).modelContainer(container))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        window.makeKeyAndOrderFront(nil)
        spin(1.2)
        for candidate in PopoutController.live where popouts == nil {
            guard candidate.state.showsAddButton else { continue }
            candidate.openQuickAdd(.inbox)
            spin(0.4)
            if views(NSTextView.self, in: content).contains(where: { !$0.isFieldEditor }) { popouts = candidate }
            candidate.closeAll()
            spin(0.3)
        }
        XCTAssertNotNil(popouts, "the window's popouts")
        popouts?.soloLifetime = .seconds(120)
    }

    private var content: NSView { window.contentView! }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    private func picture(_ name: String) {
        guard let frame = content.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func title() throws -> NSTextView {
        for _ in 0..<20 {
            if let found = views(NSTextView.self, in: content).first(where: { !$0.isFieldEditor }) { return found }
            spin(0.1)
        }
        return try XCTUnwrap(nil, "the card's title")
    }

    private func returnKey() {
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, characters: "\r",
                                          charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
    }

    private func type(_ words: String, return submits: Bool = false) throws {
        let field = try title()
        field.insertText(words, replacementRange: field.selectedRange())
        spin(0.2)
        guard submits else { return }
        window.makeFirstResponder(field)
        returnKey()
        spin(0.5)
    }

    private func escape() {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                     charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }

    private func press(_ point: NSPoint, count: Int = 1) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count,
                                                pressure: type == .leftMouseUp ? 0 : 1)!)
            spin(0.02)
        }
    }

    private func list() throws -> NSScrollView {
        try XCTUnwrap(views(NSScrollView.self, in: content).filter { $0.documentView != nil }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height })
    }

    private func scrollToTheFoot(_ list: NSScrollView) {
        let clip = list.contentView
        for _ in 0..<6 {
            let length = list.documentView?.frame.height ?? 0
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: length - clip.bounds.height))
            list.reflectScrolledClipView(clip)
            spin(0.3)
            if list.documentView?.frame.height == length { break }
        }
    }

    /// The inline card in the window, as its row in the table stands (13.5 pt of the row are above it and under it, and the list's room).
    private func card() throws -> NSRect {
        let table = try XCTUnwrap(views(NSTableView.self, in: content).first)
        let row = table.row(for: try title())
        XCTAssertGreaterThanOrEqual(row, 0)
        var card = table.convert(table.rect(ofRow: row), to: nil).insetBy(dx: 0, dy: 13.5)
        card.origin.y += ListMetrics.addRowRoom
        card.size.height -= ListMetrics.addRowRoom
        return card
    }

    private func pill() throws -> NSRect {
        let reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: content).last, "a toast is up")
        return reader.convert(reader.bounds, to: nil)
    }

    /// The toast's place with nothing in its way.
    private func usualPlace() throws -> NSRect {
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        popouts.showAdded(.task(task.id), to: "Inbox")
        spin(0.6)
        let place = try pill()
        popouts.dismissSoloToast()
        spin(0.4)
        return place
    }

    /// Off the card wherever that stands, and in its own place when the card is nowhere near it.
    private func check(_ usual: NSRect, _ when: String, line: UInt = #line) throws {
        let pill = try pill(), card = try card()
        XCTAssertTrue(pill.intersection(card).isEmpty, "\(when): the toast \(pill) lies over the card \(card)", line: line)
        if !usual.insetBy(dx: -9, dy: -9).intersects(card) {
            XCTAssertEqual(pill.minY, usual.minY, accuracy: 1, "\(when): the card is out of the way (\(card)), the toast is not back", line: line)
        }
    }

    /// One task after another in a list that grows down to the window's foot.
    func testAddingOneAfterAnother() throws {
        try open(tasks: 5)
        let usual = try usualPlace()
        popouts.openQuickAdd(.today, placement: .inline("list"))
        spin(0.6)
        for index in 0..<TestDepth.of(3, whole: 5) {
            try type("New \(index) today", return: true)
            XCTAssertNotNil(popouts.addedToast)
            spin(0.5)
            try check(usual, "added \(index + 1)")
        }
        picture("219d after five")
    }

    /// The toast up, two fingers over the list: the card goes through the toast's corner and out of it again.
    func testScrollingTheListUnderTheToast() throws {
        try open(tasks: 60)
        let usual = try usualPlace(), scrolling = try list()
        scrollToTheFoot(scrolling)
        popouts.openQuickAdd(.today, placement: .inline("list"))
        spin(0.5)
        scrollToTheFoot(scrolling)
        try type("Buy milk today", return: true)
        scrollToTheFoot(scrolling)
        try check(usual, "at the foot")
        picture("219d at the foot")
        // Down the list and up again, 40 points at a time.
        for (dy, how) in [(8, "back"), (-8, "to the foot")] as [(Int32, String)] {
            for step in 1...3 {
                let reports = Rev219Trackpad.gesture([(0, dy)] + Array(repeating: (0, dy), count: 4), pause: 0.15)
                Rev219Trackpad.play(reports, at: NSPoint(x: 600, y: 420), in: window, atOnce: true, rest: 0.5)
                try check(usual, "\(how) \(step)")
            }
        }
        picture("219d scrolled")
    }

    /// The window made shorter and taller with the toast up: the card comes into the toast's corner and leaves it.
    func testResizingTheWindowUnderTheToast() throws {
        try open(tasks: 7, size: NSSize(width: 1000, height: 940))
        let usual = try usualPlace()
        popouts.openQuickAdd(.today, placement: .inline("list"))
        spin(0.5)
        try type("Buy milk today", return: true)
        for height in TestDepth.of([940, 800, 680, 940], whole: [940, 860, 800, 740, 680, 760, 860, 940] as [CGFloat]) {
            window.setFrame(NSRect(x: -6000, y: 200, width: 1000, height: height), display: true)
            spin(0.6)
            try check(usual, "\(Int(height)) high")
        }
    }

    /// The inline card closed: nothing is in the toast's way any more, now or for the next toast.
    func testNothingIsLeftOfACardThatHasGone() throws {
        try open(tasks: 60)
        let usual = try usualPlace(), scrolling = try list()
        for how in ["Escape", "at once", "for the panel"] {
            scrollToTheFoot(scrolling)
            popouts.openQuickAdd(.today, placement: .inline("list"))
            spin(0.5)
            try type("Buy milk today", return: true)
            XCTAssertGreaterThan(try pill().minY, usual.minY + 40, "it stands above the card")
            switch how {
            case "Escape": escape()
            case "at once": popouts.closeInline("list")
            default: popouts.openQuickAdd(.today)
            }
            spin(1)
            XCTAssertFalse(popouts.state.isInlineOpen("list"), "\(how): the card has gone")
            picture("219d the card gone, \(how)")
            if how != "for the panel" {
                XCTAssertEqual(try pill().minY, usual.minY, accuracy: 1, "\(how): back in its place")
            } else {
                try type("Call Sam today", return: true)
                XCTAssertEqual(try pill().minY, usual.minY, accuracy: 1, "\(how): the panel's toast")
            }
            popouts.dismissSoloToast()
            popouts.closeAll()
            spin(0.5)
        }
    }

    /// Two clicks on Add in a row, as many people click everything: one task added, and nothing opened.
    func testADoubleClickOnAddOpensNothing() throws {
        try open(tasks: 60)
        let scrolling = try list()
        for gap in TestDepth.of([0.12], whole: [0.06, 0.12, 0.2]) {
            scrollToTheFoot(scrolling)
            popouts.openQuickAdd(.today, placement: .inline("list"))
            spin(0.5)
            scrollToTheFoot(scrolling)
            try type("Buy milk today")
            let card = try card()
            // The Add pill's middle: 16 pt and half its 56 in from the card's right edge, 12 and half its 34 up from its foot.
            let add = NSPoint(x: card.maxX - 28.5 - 44, y: card.minY + 29)
            let before = try context.fetchCount(FetchDescriptor<TaskItem>())
            press(add)
            spin(gap)
            press(add, count: 2)
            spin(0.5)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), before + 1, "\(gap) s: added once")
            XCTAssertNil(popouts.task, "\(gap) s: the second click went to the toast on its way up, and the editor is open")
            popouts.closeAll()
            popouts.dismissSoloToast()
            spin(0.5)
        }
    }

    // MARK: Upcoming's board

    @Observable final class BoardWindow { var window = UpcomingWindow() }

    private struct Board: View {
        let shown: BoardWindow
        let items: [UpcomingView.Entry]
        var body: some View {
            @Bindable var shown = shown
            UpcomingBoard(board: UpcomingBoardModel(items: items, window: shown.window, now: Date(), showOverdue: false),
                          window: $shown.window, now: Date())
        }
    }

    /// A long day in the board's third column with "Buy milk" added from its card, the toast above that.
    private func addOnTheBoard() throws {
        let day = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: Date()))!
        var items: [UpcomingView.Entry] = []
        for index in 0..<14 {
            let task = TaskItem(title: "Task \(index)")
            task.dueDate = day
            context.insert(task)
            items.append(UpcomingView.Entry(.own(task)))
        }
        try context.save()
        popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.soloLifetime = .seconds(120)
        window = NSWindow(contentRect: NSRect(x: -6000, y: 200, width: 880, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Board(shown: BoardWindow(), items: items).popoutHost(popouts, style: .panel).environment(popouts)
            .modelContainer(container).preferredColorScheme(.dark))
        host.frame = NSRect(x: 0, y: 0, width: 880, height: 640)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        spin(0.6)
        popouts.openQuickAdd(.day(day), placement: .inline(BoardInlineAdd.key(for: day)))
        spin(0.7)
        try type("Buy milk", return: true)
        XCTAssertNotNil(popouts.addedToast)
        spin(0.5)
    }

    /// The board's card closed with Escape: the toast goes back to its corner.
    func testTheToastGoesBackWhenTheBoardsCardHasGone() throws {
        try addOnTheBoard()
        let lifted = try pill()
        XCTAssertGreaterThan(lifted.minY, 60, "it stands above the card")
        window.makeFirstResponder(try title())
        escape()
        spin(1)
        XCTAssertFalse(popouts.state.isQuickAddOpen)
        XCTAssertNotNil(popouts.addedToast)
        picture("219d the board's card gone")
        XCTAssertEqual(try pill().minY, 16, accuracy: 1, "it still stands above a card that has gone")
    }

    /// The board scrolled sideways, and the day's column up and down, with the toast up: never over the card, and back in its
    /// corner once the card is elsewhere.
    func testTheBoardScrolledUnderTheToast() throws {
        try addOnTheBoard()
        // The columns' scroll views are inside the board's.
        @MainActor func scrollViews(in view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap { scrollViews(in: $0) }
        }
        let outer = scrollViews(in: content), scrolls = outer + outer.flatMap { $0.subviews.flatMap { scrollViews(in: $0) } }
        let board = try XCTUnwrap(scrolls.first { ($0.documentView?.frame.width ?? 0) > $0.contentView.bounds.width + 100 })
        let column = try XCTUnwrap(scrolls.first { $0 !== board && ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 100 })
        @MainActor func check(_ when: String) throws {
            let field = try title()
            let words = field.convert(field.bounds, to: nil)
            // The card around its words: 12 in from its sides, about 12 above them and 94 under them.
            let card = NSRect(x: words.minX - 12, y: words.minY - 94, width: 258, height: words.height + 106)
            let pill = try pill()
            XCTAssertTrue(pill.insetBy(dx: 1, dy: 1).intersection(card).isEmpty, "\(when): the toast \(pill) lies over the card \(card)")
            if !NSRect(x: pill.minX, y: 16, width: pill.width, height: 48).insetBy(dx: -12, dy: -12).intersects(card) {
                XCTAssertEqual(pill.minY, 16, accuracy: 1, "\(when): the card is out of the way, the toast is not back")
            }
        }
        try check("as added")
        for x in [120, 260, 400, 260, 120, 0] as [CGFloat] {
            board.contentView.scroll(to: NSPoint(x: x, y: board.contentView.bounds.origin.y))
            board.reflectScrolledClipView(board.contentView)
            spin(0.5)
            try check("sideways \(Int(x))")
        }
        let foot = column.contentView.bounds.origin.y
        for y in [40, 90, 40, 0] as [CGFloat] {
            column.contentView.scroll(to: NSPoint(x: 0, y: foot - y))
            column.reflectScrolledClipView(column.contentView)
            spin(0.5)
            try check("up \(Int(y))")
        }
    }

    /// Two fingers sideways over the toast in the whole app: gone. Also after a chip's card was open, whose layer stays in the
    /// window.
    func testASwipeInTheWholeApp() throws {
        try open(tasks: 60)
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        for (reports, how) in [(Rev219Trackpad.swipe, "at once"), ([Rev219Trackpad.resting] + Rev219Trackpad.swipe, "fingers put down first")] {
            popouts.showAdded(.task(task.id), to: "Inbox")
            spin(0.6)
            let place = try pill()
            Rev219Trackpad.play(reports, at: NSPoint(x: place.midX, y: place.midY), in: window)
            XCTAssertNil(popouts.addedToast, how)
            popouts.dismissSoloToast()
            spin(0.3)
        }
    }
}

/// The toast yields to the next task (`nextTask`): letters on the heels of Return, a card put back at launch.
@MainActor
final class Rev219NextTaskTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suite = ""
    private static var kept: [ModelContainer] = []
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        try context.save()
        suite = "rev219c-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
    }

    private func spin(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// The Mac's quick-add panel over an empty window.
    private func panel(stored: QuickAddDraft? = nil, _ body: (PopoutController, NSWindow, NSTextView) throws -> Void) throws {
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        if let stored { QuickAddDraftStore.save(stored, card: UUID(), to: defaults) } else { popouts.openQuickAdd(.inbox) }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Color.clear.frame(width: 900, height: 600).popoutHost(popouts, style: .panel)
            .environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { popouts.closeAll(); window.contentView = nil; spin(0.05); window.orderOut(nil); window.close() }
        spin(0.7)
        try body(popouts, window, try XCTUnwrap(views(NSTextView.self, in: host).first, "the card's title"))
    }

    private func returnKey(_ window: NSWindow, _ title: NSTextView) {
        window.makeFirstResponder(title)
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, characters: "\r",
                                          charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
    }

    private func empty(_ title: NSTextView) {
        title.insertText("", replacementRange: NSRange(location: 0, length: title.string.utf16.count))
    }

    /// Twenty tasks, each followed at once by the next one's first letter: the toast of the last is never left over it.
    func testTheToastIsNeverLeftOverALetterOnTheHeelsOfReturn() throws {
        try panel { popouts, window, title in
            var left: [Int] = []
            for round in 0..<TestDepth.of(8, whole: 20) {
                title.insertText("Buy milk", replacementRange: title.selectedRange())
                spin(0.05)
                returnKey(window, title)
                title.insertText("e", replacementRange: title.selectedRange())
                spin(0.3)
                XCTAssertEqual(title.string, "e")
                if popouts.addedToast != nil {
                    left.append(round)
                    XCTAssertTrue(popouts.nextTaskIsBegun)
                }
                popouts.dismissSoloToast()
                empty(title)
                spin(0.05)
            }
            XCTAssertEqual(left, [], "the toast is up over the next task in \(left.count)")
        }
    }

    /// The same words again on the heels of Return (pasted twice): the card holds the next task as it held the last.
    func testTheSameWordsAgainOnTheHeelsOfReturn() throws {
        try panel { popouts, window, title in
            title.insertText("Buy milk", replacementRange: title.selectedRange())
            spin(0.2)
            returnKey(window, title)
            title.insertText("Buy milk", replacementRange: title.selectedRange())
            spin(0.6)
            XCTAssertEqual(title.string, "Buy milk")
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 1)
            XCTAssertTrue(popouts.nextTaskIsBegun, "the next task is begun, and Open would close its card")
            XCTAssertNil(popouts.addedToast)
        }
    }

    /// A card put back at launch with typing in it: begun from the start, and once it is added its toast comes up and yields as
    /// any other.
    func testACardPutBackAtLaunch() throws {
        try panel(stored: QuickAddDraft(context: .inbox, text: "Half a thought")) { popouts, window, title in
            XCTAssertEqual(title.string, "Half a thought")
            XCTAssertTrue(popouts.nextTaskIsBegun)
            returnKey(window, title)
            spin(0.6)
            XCTAssertEqual(popouts.addedToast?.message, "Added to Inbox")
            XCTAssertFalse(popouts.nextTaskIsBegun)
            title.insertText("C", replacementRange: title.selectedRange())
            spin(0.4)
            XCTAssertNil(popouts.addedToast)
            XCTAssertTrue(popouts.nextTaskIsBegun)
        }
    }

    // MARK: What opening a card costs the list behind it

    final class Count { var updates = 0 }

    /// A native view in a row, as the rows' swipes and fields are.
    private struct Native: NSViewRepresentable {
        let count: Count
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { count.updates += 1 }
    }

    /// Opening and closing the quick-add card changes nothing in the list behind it, so it draws nothing there again.
    func testOpeningTheCardLeavesTheListBehindItAlone() throws {
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        let plain = Count(), pinned = Count()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = VStack {
            Native(count: plain)
            // The same with the one value the card changes held as it was.
            Native(count: pinned).environment(\.toastScrolls, .list)
        }
        let host = NSHostingView(rootView: root.frame(width: 900, height: 600).popoutHost(popouts, style: .panel)
            .environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        window.contentView = host
        window.orderFront(nil)
        defer { popouts.closeAll(); window.contentView = nil; spin(0.05); window.orderOut(nil); window.close() }
        spin(0.7)
        plain.updates = 0
        pinned.updates = 0
        popouts.openQuickAdd(.inbox)
        spin(0.7)
        popouts.closeQuickAdd()
        spin(0.7)
        XCTAssertEqual(plain.updates, 0, "updated \(plain.updates) times for one card opened and closed")
    }
}
#endif
