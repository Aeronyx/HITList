#if DEBUG || RESPONSE_PROBE
import SwiftUI
import SwiftData
import QuartzCore
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// How long a tap waits for its answer (round 46, brief 248; George: "it only registers like a full second after I press the empty circle"):
/// the autopilot's plan `taps`, on a store that `-seedGrownStore` made (`150,4800,8,5` is George's shape).
///
/// It presses what a person presses: on the Mac the mouse goes down and up on a row's circle and Return is pressed in quick add's card,
/// through the window's own events; on the iPhone the circle's and the pill's own buttons (`ProbePress`). It writes for each press
/// `tap <name> answer <ms> busy <ms> longest <ms> settled <ms> runs <from>-<to> …`:
/// - `answer`: from the press to the end of the commit that sends the filled circle, or the emptied card, to the screen;
/// - `busy`, `longest`, `settled`: the main thread's work in the four seconds after it, its longest run, and the end of its last one of
///   4 ms or more; `runs`: when it worked for 3 ms or more.
///
/// Arguments: `-tapsPlan cold,warm,rest,front` (and `services`: the work that follows, timed), `-tapsList today|inbox|group|label`, `-tapsAfter <s>` (the first press so long after the rows
/// stand), `-tapsTimes <n>`, `-tapsMark YES` (for a film on the iPhone: a square in the corner that turns over as each press is made), `-tapsSample "check warm 1,add cold"`: whose work it was, for those presses (`ResponseSampler`).
@MainActor
enum ResponseTaps {
    enum Answer { case check, card, open }

    private static var awaited: Answer?
    private static var answeredAt: CFTimeInterval?
    private static var isOnItsWay = false

    /// From the body that draws the answer.
    static func draws(_ answer: Answer) {
        guard awaited == answer, answeredAt == nil, !isOnItsWay else { return }
        isOnItsWay = true
        afterCommit {
            isOnItsWay = false
            if answeredAt == nil { answeredAt = CACurrentMediaTime() }
        }
    }

    /// Core Animation's own word that what was drawn has been handed over (no public one: this is a probe's).
    private static func afterCommit(_ work: @escaping @MainActor () -> Void) {
        let name = NSSelectorFromString("addCommitHandler:forPhase:")
        guard let method = class_getClassMethod(CATransaction.self, name) else { return DispatchQueue.main.async { MainActor.assumeIsolated(work) } }
        typealias Add = @convention(c) (AnyClass, Selector, @escaping @convention(block) () -> Void, Int32) -> Void
        unsafeBitCast(method_getImplementation(method), to: Add.self)(CATransaction.self, name, { MainActor.assumeIsolated(work) }, 2)
    }

    private static func say(_ line: String) { ResponseProbe.writeLine(line + "\n") }
    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private static func argument(_ name: String) -> String? { UserDefaults.standard.string(forKey: name) }

    /// How long a press is looked at.
    private static let window = 4.0

    private static func press(_ name: String, _ answer: Answer, _ act: () -> Void) async {
        let sampled = argument("tapsSample")?.split(separator: ",").contains { $0 == name || $0 == "all" } ?? false
        let sampler = sampled ? ResponseSampler(seconds: window + 1) : nil
        sampler?.start()
        (awaited, answeredAt) = (answer, nil)
        #if os(iOS)
        showMark()
        #endif
        let t0 = CACurrentMediaTime()
        act()
        await pause(window)
        await pause(0.03) // the run that ends as this one begins is counted when it ends
        awaited = nil
        sampler?.stop()
        let all = ResponseProbe.work(from: t0, to: t0 + window), spans = ResponseProbe.spans(from: t0, to: t0 + window)
        let settled = spans.split(separator: " ").last?.split(separator: "-").last.map(String.init) ?? "0"
        say(String(format: "tap %@ answer %.0f busy %.0f longest %.0f settled %@ runs %@", name.replacingOccurrences(of: " ", with: "_"),
                   ((answeredAt ?? .nan) - t0) * 1000, all.busy * 1000, all.longest * 1000, settled, spans))
        if let sampler { say("sampled \(name)\n" + sampler.report(from: t0, to: t0 + window, least: Double(argument("tapsLeast") ?? "") ?? 2) + "\n") }
    }

    // MARK: - The plan

    static func tour() async {
        for _ in 0..<400 where ProbeDriver.shared.modelContext == nil { await pause(0.05) }
        guard let context = ProbeDriver.shared.modelContext else { return say("taps no context") }
        guard ResponseAutopilot.isSeededStore(context, groups: 1, labels: 2) else { return say("taps refused: not a store -seedGrownStore made") }
        let plan = Set((argument("tapsPlan") ?? "cold,warm,rest,front").split(separator: ",").map(String.init))
        if let list = list(in: context) {
            ProbeDriver.shared.send(.open(list))
            await pause(0.3)
        }
        for _ in 0..<400 where place == nil { await pause(0.05) }
        say("taps rows stand \(LaunchTiming.milliseconds() ?? -1) ms after the process began, \(shape(of: context))")
        let times = Int(argument("tapsTimes") ?? "") ?? 5, began = Date()
        await pause(Double(argument("tapsAfter") ?? "") ?? 1)
        if plan.contains("cold") {
            await check("check cold")
            await add("add cold", in: context)
            await check("check cold again")
        }
        if plan.contains("warm") {
            for n in 1...times { await check("check warm \(n)") }
            for n in 1...times { await add("add warm \(n)", in: context) }
        }
        if plan.contains("rest") {
            await pause(45)
            await check("check after a rest")
            await pause(45)
            await add("add after a rest", in: context)
        }
        if plan.contains("front") {
            for n in 1...2 {
                await pause(8)
                comesForward()
                await pause(0.4)
                await check("check in front \(n)")
                await pause(8)
                comesForward()
                await pause(0.4)
                await add("add in front \(n)", in: context)
            }
        }
        if plan.contains("services") { ResponseAutopilot.timeServices(context) }
        engineWords(since: began)
        say("taps over, \(shape(of: context))")
    }

    /// What a person's sync log says of it: from each save to the engine's next word, which needs the main thread. The one number there is of
    /// George's own devices (`ROUND-46.md`).
    private static func engineWords(since began: Date) {
        let entries = SyncLog.shared.entries().filter { $0.date >= began }
        for (index, save) in entries.enumerated() where save.kind == .save {
            guard let word = entries[(index + 1)...].prefix(6).first(where: { $0.message.contains("Waiting to go") }) else { continue }
            say(String(format: "log %@ %.0f ms to the engine's word", save.message.contains("inserted") ? "added" : "changed", word.date.timeIntervalSince(save.date) * 1000))
        }
    }

    private static func list(in context: ModelContext) -> SidebarItem? {
        switch argument("tapsList") {
        case "inbox": .inbox
        case "group": (try? context.fetch(FetchDescriptor<Project>()))?.first { $0.name == "Grown 1" }.map { .project($0.id) }
        case "label": (try? context.fetch(FetchDescriptor<TaskLabel>()))?.first { $0.name == "grown-1" }.map { .label($0.id) }
        case "today": .today
        default: nil
        }
    }

    private static func shape(of context: ModelContext) -> String {
        let all = (try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? -1
        let done = (try? context.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted }))) ?? -1
        return "\(all) tasks, \(done) completed"
    }

    /// As the app is told that it is in front again (`NSApplication`'s and `UIApplication`'s word, and the scene's): it can't be sent away and
    /// called back with nobody there.
    private static func comesForward() {
        #if os(macOS)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #else
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        #endif
        SyncEngine.shared?.cameForward()
        if let context = ProbeDriver.shared.modelContext { Task { await NotificationScheduler.reschedule(context: context) } }
    }

    private static var number = 0

    private static func add(_ name: String, in context: ModelContext) async {
        number += 1
        #if os(macOS)
        let isInline = argument("tapsCard") != "floating"
        #else
        let isInline = false
        #endif
        guard let popouts = PopoutController.live.first(where: \.state.showsAddButton) else { return say("tap \(name) no window to add in") }
        #if os(macOS)
        if isInline { await goToTheFoot() }
        #endif
        await press(name + " opens the card", .open) { popouts.openQuickAdd(.today, placement: isInline ? .inline("list") : .floating) }
        guard type("Probe \(number) something to do today") else { return say("tap \(name) no card") }
        await pause(0.8)
        await press(name, .card, pressAdd)
        popouts.closeAll()
        await pause(0.8)
    }

    #if os(macOS)
    // MARK: - The Mac: its window's own events

    private static var main: NSWindow? { MacWindowKeeper.shared.mainWindow }

    private static func views<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    /// The first circle that is whole in the page's list, in the window's coordinates.
    private static var place: NSPoint? {
        guard let window = main, let table = views(NSTableView.self, in: window.contentView).max(by: { $0.bounds.width < $1.bounds.width }),
              let clip = table.enclosingScrollView?.contentView else { return nil }
        let top = clip.bounds.minY + (table.enclosingScrollView?.contentInsets.top ?? 0) + 40
        for row in 0..<table.numberOfRows {
            let rect = table.rect(ofRow: row)
            // A task's row; "Add task" at the end is taller.
            guard rect.minY >= top, rect.maxY < clip.bounds.maxY - 20, (45...90).contains(rect.height), let view = table.rowView(atRow: row, makeIfNecessary: false) else { continue }
            return view.convert(NSPoint(x: 37, y: view.isFlipped ? 19 : view.bounds.height - 19), to: nil)
        }
        return nil
    }

    /// "Add task" and its card are the list's last row.
    private static func goToTheFoot() async {
        for _ in 0..<4 {
            guard let table = views(NSTableView.self, in: main?.contentView).max(by: { $0.bounds.width < $1.bounds.width }), table.numberOfRows > 0 else { return }
            table.scrollRowToVisible(table.numberOfRows - 1)
            await pause(0.3)
        }
    }

    private static func check(_ name: String) async {
        guard let window = main, let place else { return say("tap \(name) no row") }
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        // Nobody's event first: a table asks the last one the app took whether a click is its own.
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        _ = NSApp.nextEvent(matching: .applicationDefined, until: Date(), inMode: .default, dequeue: true)
        // The release is in the queue before the press, which may wait for it in a loop of its own.
        if !window.isKeyWindow { window.makeKey() }
        await press(name, .check) {
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            window.sendEvent(event(.leftMouseDown))
            if let up = NSApp.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { window.sendEvent(up) }
        }
        if answeredAt == nil {
            let hit = window.contentView?.superview?.hitTest(place)
            say("tap \(name) did nothing: key \(window.isKeyWindow) active \(NSApp.isActive) at \(place) hit \(hit.map { "\(Swift.type(of: $0))" } ?? "nothing") open \(PopoutController.live.map(\.state.isTaskOpen))")
        }
    }

    private static func type(_ words: String) -> Bool {
        guard let field = NSApp.windows.lazy.flatMap({ views(NSTextView.self, in: $0.contentView) }).first(where: { !$0.isFieldEditor }) else { return false }
        field.window?.makeFirstResponder(field)
        field.insertText(words, replacementRange: field.selectedRange())
        return true
    }

    private static func pressAdd() {
        guard let field = NSApp.windows.lazy.flatMap({ views(NSTextView.self, in: $0.contentView) }).first(where: { !$0.isFieldEditor }), let window = field.window else { return }
        window.makeFirstResponder(field)
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
    }
    #else
    // MARK: - The iPhone: the buttons' own presses

    private static var mark: UIWindow?

    /// On the screen before anything of the press is.
    private static func showMark() {
        guard argument("tapsMark") != nil, let scene = windows.first?.windowScene else { return }
        let mark = self.mark ?? UIWindow(windowScene: scene)
        if self.mark == nil {
            self.mark = mark
            (mark.frame, mark.windowLevel, mark.rootViewController) = (CGRect(x: 0, y: 0, width: 24, height: 24), .alert + 1, UIViewController())
            mark.isUserInteractionEnabled = false
            mark.isHidden = false
        }
        mark.backgroundColor = mark.backgroundColor == .red ? .green : .red
        CATransaction.flush()
    }

    private static var windows: [UIWindow] { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden } }

    private static func views<T: UIView>(_ type: T.Type) -> [T] {
        func all(_ view: UIView) -> [T] { ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return windows.flatMap(all)
    }

    /// Those that are seen: a list keeps the cells of rows that have gone, hidden where they were.
    private static func buttons(_ name: String) -> [ProbePress.Target] {
        views(ProbePress.Target.self).filter { $0.name == name && $0.window != nil && !sequence(first: $0 as UIView, next: \.superview).contains { $0.isHidden || $0.alpha == 0 } }
    }

    /// The first circle that is whole between the title and the bar.
    private static var place: ProbePress.Target? {
        func top(_ target: ProbePress.Target) -> CGFloat { target.convert(target.bounds, to: nil).minY }
        return buttons("check").filter { top($0) > 130 && top($0) < ($0.window?.bounds.height ?? 0) - 150 }.min { top($0) < top($1) }
    }

    private static func check(_ name: String) async {
        guard let target = place else { return say("tap \(name) no row") }
        await press(name, .check) { target.press() }
    }

    private static func type(_ words: String) -> Bool {
        guard let field = views(HighlightUITextView.self).first else { return false }
        field.becomeFirstResponder()
        field.insertText(words)
        return true
    }

    private static func pressAdd() { buttons("add").last?.press() }
    #endif
}

#if os(iOS)
/// Lies behind a button and can press it, where a plan of the probe's runs: a finger can't be made up inside the app.
struct ProbePress: UIViewRepresentable {
    let name: String
    let press: () -> Void

    final class Target: UIView {
        var name = ""
        var press: () -> Void = {}
    }

    func makeUIView(context: Context) -> Target {
        let view = Target()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Target, context: Context) { (view.name, view.press) = (name, press) }
}
#endif

extension View {
    /// What a plan of the probe's presses (`ResponseTaps`): nothing unless one runs, and nothing on the Mac, which takes made-up events.
    @ViewBuilder
    func probePress(_ name: String, _ press: @escaping () -> Void) -> some View {
        #if os(iOS)
        if ResponseAutopilot.isAsked { background(ProbePress(name: name, press: press)) } else { self }
        #else
        self
        #endif
    }
}
#endif
