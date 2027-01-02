#if DEBUG || RESPONSE_PROBE
import SwiftUI
import SwiftData
import QuartzCore
import Observation
import HITListCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Brief 164 (round 33): how long the app takes to answer, and why. Debug only, and only with `-responseProbe YES` (or
/// `-responseAutopilot YES`, brief 168). Nothing in a released build, nothing without the argument; a Release build for
/// measuring compiles it in with `OTHER_SWIFT_FLAGS='$(inherited) -D RESPONSE_PROBE'` on the xcodebuild command line,
/// so no project file changes. On the iPhone since brief 164; on the Mac since brief 193 (the autopilot's steps, the
/// red button's close and the window's return; no per-tap lines).
///
/// It writes to `tmp/response-probe.txt` in the app's container (on a device: `xcrun devicectl device copy from …
/// --domain-type appDataContainer --source tmp/response-probe.txt`) and prints each line to standard output as
/// `responseProbe <line>` (a Mac build opened with `open --stdout <file>` keeps them without reading its container).
/// For every finger lifted (iPhone) it writes one line:
/// - `start`: milliseconds from the finger's lift to the first main-thread run of 4 ms or more. A long `start` with
///   the main thread idle is a tap recognized late (a gesture waiting on another, a control under something that
///   takes the touch first); a short one means the app went to work at once.
/// - `busy`: milliseconds the main thread worked in the 1.5 s after the lift, `longest` its longest single run,
///   `settled` the end of the last run of 4 ms or more: a slow answer is a large `busy` and `longest`.
/// - `view`: the class of the view the finger touched.
/// The main thread's runs are measured between the run loop's waking and its going back to sleep
/// (`CFRunLoopObserver`), as the system's own hang detection does: since round 46 with Core Animation's commit at the end of
/// each, which is where SwiftUI lays out and draws (its observer has the order 2,000,000; ours was before it).
@MainActor
enum ResponseProbe {
    private static var started = false
    private static var observers: [CFRunLoopObserver] = []
    private static var wokeAt: CFTimeInterval = 0
    /// Main-thread runs of 4 ms or more: (start, end) in `CACurrentMediaTime`.
    private static var runs: [(CFTimeInterval, CFTimeInterval)] = []
    #if os(iOS)
    private static var pending: [(lift: CFTimeInterval, view: String)] = []
    private static var count = 0
    #endif
    private static var restFrom: CFTimeInterval = 0
    private static let file = FileManager.default.temporaryDirectory.appendingPathComponent("response-probe.txt")

    static var isAsked: Bool {
        UserDefaults.standard.bool(forKey: "responseProbe") || ResponseAutopilot.isAsked
    }
    /// Every main-thread run of 0.5 ms or more, for the autopilot's steps (`runs` keeps only those of 4 ms).
    fileprivate static var allRuns: [(CFTimeInterval, CFTimeInterval)] = []
    /// How many times the main run loop woke: at rest a screen that draws nothing wakes it seldom.
    fileprivate static var wakes = 0

    static func startIfAsked() {
        guard isAsked, !started else { return }
        started = true
        try? "# n view start busy longest settled (ms after the finger's lift)\n".write(to: file, atomically: true, encoding: .utf8)
        func observe(_ activity: CFRunLoopActivity, order: CFIndex, _ look: @escaping @MainActor (CFTimeInterval) -> Void) {
            guard let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order, { _, _ in
                let now = CACurrentMediaTime()
                MainActor.assumeIsolated { look(now) }
            }) else { return }
            observers.append(observer)
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
        observe(.afterWaiting, order: .min) { now in
            wokeAt = now
            wakes += 1
        }
        observe(.beforeWaiting, order: .max) { now in
            if wokeAt > 0, now - wokeAt >= 0.004 { runs.append((wokeAt, now)) }
            if wokeAt > 0, now - wokeAt >= 0.0005 { allRuns.append((wokeAt, now)) }
            wokeAt = 0
            report(now: now)
        }
        #if os(iOS)
        attach()
        #endif
        ResponseAutopilot.startIfAsked()
    }

    /// The main thread's runs between two moments (the autopilot's steps).
    static func work(from: CFTimeInterval, to: CFTimeInterval) -> (busy: Double, longest: Double, count: Int) {
        let span = allRuns.filter { $0.1 > from && $0.0 < to }
        let lengths = span.map { min($0.1, to) - max($0.0, from) }
        return (lengths.reduce(0, +), lengths.max() ?? 0, span.count)
    }

    /// The main thread's runs of 3 ms and more between two moments, each as its start and end in milliseconds after the first.
    static func spans(from: CFTimeInterval, to: CFTimeInterval) -> String {
        allRuns.filter { $0.1 > from && $0.0 < to && $0.1 - $0.0 >= 0.003 }
            .map { String(format: "%.0f-%.0f", max(0, $0.0 - from) * 1000, ($0.1 - from) * 1000) }.joined(separator: " ")
    }

    /// When the longest main-thread run between two moments ended.
    fileprivate static func longestRunEnd(from: CFTimeInterval, to: CFTimeInterval) -> CFTimeInterval? {
        allRuns.filter { $0.1 > from && $0.0 < to }.max { ($0.1 - $0.0) < ($1.1 - $1.0) }?.1
    }

    static func writeLine(_ line: String) { write(line) }

    #if os(iOS)
    /// Watches every touch of every window without taking one (`cancelsTouchesInView` off, never recognized).
    private static func attach() {
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows where !(window.gestureRecognizers ?? []).contains(where: { $0 is Watcher }) {
                window.addGestureRecognizer(Watcher())
            }
        }
        if !started { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { attach() } // windows the app opens later (sheets)
    }

    fileprivate static func lifted(at time: CFTimeInterval, view: UIView?) {
        let name = view.map { String(describing: type(of: $0)) } ?? "?"
        pending.append((time, name))
    }
    #endif

    private static func report(now: CFTimeInterval) {
        #if os(iOS)
        while let first = pending.first, now - first.lift > 1.5 {
            pending.removeFirst()
            let window = runs.filter { $0.1 > first.lift && $0.0 < first.lift + 1.5 }
            let busy = window.reduce(0) { $0 + ($1.1 - max($1.0, first.lift)) }
            let longest = window.map { $0.1 - max($0.0, first.lift) }.max() ?? 0
            let start = window.first.map { max(0, $0.0 - first.lift) } ?? -0.001
            let settled = window.last.map { $0.1 - first.lift } ?? 0
            count += 1
            let line = String(format: "%d %@ %.0f %.0f %.0f %.0f\n", count, first.view, start * 1000, busy * 1000,
                              longest * 1000, settled * 1000)
            write(line)
        }
        #endif
        // Every 5 s: how much the main thread worked, touched or not (a busy thread at rest answers every tap late).
        if restFrom == 0 { restFrom = now }
        if now - restFrom >= 5 {
            let span = runs.filter { $0.1 > restFrom }
            let busy = span.reduce(0) { $0 + ($1.1 - max($1.0, restFrom)) }
            write(String(format: "rest %.1fs busy %.0f longest %.0f runs %d\n", now - restFrom, busy * 1000,
                         (span.map { $0.1 - $0.0 }.max() ?? 0) * 1000, span.count))
            restFrom = now
        }
        runs.removeAll { $0.1 < now - 7 }
        if allRuns.count > 40_000 { allRuns.removeFirst(20_000) }
    }

    private static func write(_ line: String) {
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        }
        print("responseProbe", line, terminator: "")
        fflush(stdout)
    }

    #if os(iOS)
    private final class Watcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches { ResponseProbe.lifted(at: touch.timestamp, view: touch.view) }
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

        override func reset() { super.reset() }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { false }
    }
    #endif
}

#if os(iOS)
/// Round 43: the moment of each step in a film of the run (`xcrun simctl io <udid> recordVideo`): a square in the window's top corner goes
/// from black to white or back, on the screen in the next frame whatever the app does then. What a finger would see is counted from it:
/// how long after the tap the bar changed, and the page.
@MainActor
private enum ProbeMarker {
    private static let square = CALayer()
    private static var isWhite = false

    static func flip() {
        guard UserDefaults.standard.bool(forKey: "autopilotMarker"),
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if square.superlayer == nil {
            square.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
            square.zPosition = 1000
            window.layer.addSublayer(square)
        }
        isWhite.toggle()
        square.backgroundColor = (isWhite ? UIColor.white : UIColor.black).cgColor
        CATransaction.commit()
        CATransaction.flush()
    }
}
#endif

/// Brief 168 (round 34): the app drives itself, so it can be measured with nobody's finger and no XCUITest (whose
/// accessibility queries keep the app's main thread busy). With `-responseAutopilot YES` it runs a plan, chosen with
/// `-autopilotPlan`:
/// - none (the iPhone's default, brief 168): each tab in turn three times through the shell's own state, a minute's
///   rest on each, then Settings, each of its pages pushed, scrolled top to bottom and popped, twice;
/// - `store` (brief 193, iPhone and Mac): the lists of a grown store (`-seedGrownStore`): each list opened three
///   times (Inbox, Today, Upcoming in both layouts, the Flipboard, Browse on the iPhone, the Group "Grown 1", the label
///   "grown-1", the filter "Grown p1", Completed), Completed scrolled to its end, Show completed on and off in the Inbox,
///   "Grown 1" and "grown-1", then on, scrolled to the foot and off (brief 211), a search typed letter by letter, quick
///   add saved, a task completed and undone, and the work behind them timed where it runs (the sidebar's counts, the widgets' snapshot, the daily backup's snapshot,
///   Spotlight's list), memory at rest;
/// - `taps` (round 46): a task completed and one added the way a person does it, by what is pressed, and how long the answer takes
///   (`ResponseTaps`);
/// - `close` (Mac): the window put away as its red button does (`performClose`) and brought back as a Dock click does
///   (`MacWindowKeeper.reopen`), twenty times each, with `-autopilotActivate YES` the app made active first, as it is
///   when a person clicks;
/// - `store,close`: both, in that order. `-autopilotTabsOnly YES` stops the default plan after the tabs and saves.
/// For each step it writes `step <name> frame <ms> work <ms> busy <ms> longest <ms> worst <ms> slow <n>`:
/// - `frame`: from the change to the first frame that can show it (the display link's next target after the step's
///   longest main-thread run, which is the new screen being built);
/// - `work`: the main thread's work in that time; `busy` and `longest`: its work, and its longest run, in the step's
///   window (the motion included);
/// - `worst` and `slow`: the longest gap between two frames in the window, and how many gaps were over 32 ms.
/// With `-autopilotMarker YES` (iPhone) a square in the window's corner changes the moment a step begins (`ProbeMarker`), for a film.
/// Before it, `runs <name> <from>-<to> …`: the main thread's runs of 3 ms and more in the step's first 0.6 s. The first ones, end
/// to end, are the new screen being built, in which nothing the app draws moves; `frame` goes by the longest of them alone.
/// `rest <name> <s> busy <ms> longest <ms> wakes <n>` is a screen left alone; `memory <name> <MB>` the footprint;
/// `time <name> <ms>` a piece of work timed where it runs; `close`/`reopen` lines are described at `MacWindowSteps`.
@MainActor
enum ResponseAutopilot {
    static var isAsked: Bool { UserDefaults.standard.bool(forKey: "responseAutopilot") }
    private static var started = false
    #if os(macOS)
    /// Held for the run: an app opened behind others is napped, and its sleeps wake late.
    private static var activity: NSObjectProtocol?
    #endif

    static func startIfAsked() {
        guard isAsked, !started else { return }
        started = true
        #if os(iOS)
        // Minutes of nobody's finger: the screen must not lock under the run.
        UIApplication.shared.isIdleTimerDisabled = true
        #else
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                         reason: "response autopilot")
        #endif
        Task { @MainActor in await run() }
    }

    fileprivate static func say(_ line: String) { ResponseProbe.writeLine(line + "\n") }

    fileprivate static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static var plan: Set<String> {
        Set((UserDefaults.standard.string(forKey: "autopilotPlan") ?? "").split(separator: ",").map(String.init))
    }

    private static func run() async {
        let plan = plan
        if plan.contains("taps") { await ResponseTaps.tour() }
        if plan == ["taps"] { return over() }
        await pause(8)
        memory("launch")
        await rest("start", 10)
        if plan.isEmpty {
            #if os(iOS)
            await phoneTour()
            #endif
        }
        if plan.contains("store") { await storeTour() }
        #if os(macOS)
        if plan.contains("close") { await MacWindowSteps.run(times: 20) }
        #endif
        over()
    }

    private static func over() {
        say("done")
        #if os(macOS)
        // `-autopilotQuit YES`: the run's end quits the app, as ⌘Q does (a script then needs no pid to stop it).
        if UserDefaults.standard.bool(forKey: "autopilotQuit") { NSApp.terminate(nil) }
        #endif
    }

    #if os(iOS)
    /// Brief 168's plan, as it was.
    private static func phoneTour() async {
        let driver = ProbeDriver.shared
        for pass in 1...3 {
            for tab in [MobileTab.inbox, .upcoming, .browse, .flipboard, .today] {
                await step("tab \(tab.rawValue) \(pass)") { driver.send(.tab(tab)) }
                say("context \(tab.rawValue) \(driver.context)")
                await pause(0.8)
            }
        }
        memory("all visited")
        // A save with every tab visited: what each list on the way does when the store changes (on Today).
        let run = Int(Date().timeIntervalSince1970) % 100_000
        for n in 1...3 {
            let title = "Probe \(run) \(n)"
            await step("add task \(n)") { driver.send(.addTask("\(title) today")) }
            await pause(0.8)
            await step("check off \(n)", window: 1.5) { driver.send(.complete(title)) }
            await pause(0.8)
        }
        if UserDefaults.standard.bool(forKey: "autopilotTabsOnly") { return }
        for tab in [MobileTab.today, .inbox, .upcoming, .browse, .flipboard] {
            driver.send(.tab(tab))
            await pause(3)
            await rest(tab.rawValue, 60)
        }
        driver.send(.tab(.today))
        await pause(2)
        for pass in 1...2 {
            await step("settings open \(pass)", window: 1.5) { driver.send(.openSettings) }
            await pause(1)
            await scroll("settings home \(pass)")
            for page in SettingsPage.allCases {
                await step("push \(page.rawValue) \(pass)") { driver.send(.push(page)) }
                await pause(0.6)
                await scroll("\(page.rawValue) \(pass)")
                await pause(0.3)
                await step("back \(page.rawValue) \(pass)") { driver.send(.back) }
                await pause(0.6)
            }
            await step("settings close \(pass)", window: 1.5) { driver.send(.closeSettings) }
            await pause(1.5)
        }
        memory("after settings")
        await rest("today after settings", 20)
    }
    #endif

    /// Brief 193's plan: the lists of a grown store (`TaskActions.seedGrownStore`), on either device.
    /// Whether the store is one the grown-store seed made (`TaskActions.seedGrownStore`): its 30 Groups, 40 labels and
    /// its filter "Grown p1", which no person's store holds by chance (review of brief 193, finding 3). `groups` and `labels`: as many of
    /// them as the plan needs (round 46: a store of George's shape has 8 and 5).
    static func isSeededStore(_ context: ModelContext, groups wanted: Int = 30, labels wantedLabels: Int = 40) -> Bool {
        func names<T: PersistentModel>(_ type: T.Type, _ name: (T) -> String) -> Set<String> {
            Set(((try? context.fetch(FetchDescriptor<T>())) ?? []).map(name))
        }
        let groups = names(Project.self, \.name), labels = names(TaskLabel.self, \.name)
        return (1...wanted).allSatisfy { groups.contains("Grown \($0)") } && (1...wantedLabels).allSatisfy { labels.contains("grown-\($0)") }
            && names(SavedFilter.self, \.name).contains("Grown p1")
    }

    /// Keeps Upcoming's layout as it is now; the closure puts it back (or takes away one the plan set where none was).
    static func keepUpcomingLayout(in defaults: UserDefaults = AppGroup.defaults) -> () -> Void {
        let kept = defaults.string(forKey: UpcomingLayout.key)
        return {
            if let kept { defaults.set(kept, forKey: UpcomingLayout.key) } else { defaults.removeObject(forKey: UpcomingLayout.key) }
        }
    }

    /// The plan adds, completes and undoes tasks, sets Upcoming's layout and switches Show completed: only on a store
    /// the grown-store seed made (`isSeededStore`), never on a person's, and Upcoming's layout is given back at its end.
    private static func storeTour() async {
        let driver = ProbeDriver.shared
        guard let context = ProbeDriver.shared.modelContext else { return say("store no context") }
        guard isSeededStore(context) else {
            return say("store refused: not a store -seedGrownStore made (it would add tasks and change settings)")
        }
        let giveBackLayout = keepUpcomingLayout()
        defer { giveBackLayout() }
        func first<T: PersistentModel>(_ type: T.Type, _ matches: (T) -> Bool) -> T? {
            ((try? context.fetch(FetchDescriptor<T>())) ?? []).first(where: matches)
        }
        let group = first(Project.self) { $0.name == "Grown 1" }
        let label = first(TaskLabel.self) { $0.name == "grown-1" }
        let filter = first(SavedFilter.self) { $0.name == "Grown p1" }
        say("store tasks \((try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? -1) group \(group != nil) label \(label != nil) filter \(filter != nil)")
        AppGroup.defaults.set(UpcomingLayout.tasks.rawValue, forKey: UpcomingLayout.key)
        var lists: [(String, ProbeDriver.Command)] = [("inbox", .open(.inbox)), ("today", .open(.today)),
                                                       ("upcoming", .open(.upcoming)), ("flipboard", .open(.flipboard))]
        #if os(iOS)
        lists.append(("browse", .browse))
        #endif
        if let group { lists.append(("group", .open(.project(group.id)))) }
        if let label { lists.append(("label", .open(.label(label.id)))) }
        if let filter { lists.append(("filter", .open(.filter(filter.id)))) }
        lists.append(("completed", .open(.completed)))
        for pass in 1...3 {
            for (name, command) in lists {
                await step("open \(name) \(pass)", window: 1.5) { driver.send(command) }
                await pause(0.8)
            }
        }
        memory("all lists visited")
        // Upcoming in each layout.
        for pass in 1...2 {
            driver.send(.open(.today))
            await pause(1)
            await step("open upcoming-tasks \(pass)", window: 1.5) { driver.send(.open(.upcoming)) }
            await pause(0.8)
            await step("upcoming week \(pass)", window: 1.5) {
                AppGroup.defaults.set(UpcomingLayout.week.rawValue, forKey: UpcomingLayout.key)
            }
            await pause(0.8)
            driver.send(.open(.today))
            await pause(1)
            await step("open upcoming-week \(pass)", window: 1.5) { driver.send(.open(.upcoming)) }
            await pause(0.8)
            AppGroup.defaults.set(UpcomingLayout.tasks.rawValue, forKey: UpcomingLayout.key)
            await pause(0.8)
        }
        // Completed, opened and scrolled to its end.
        driver.send(.open(.today))
        await pause(1.5)
        await step("open completed", window: 2) { driver.send(.open(.completed)) }
        await pause(1)
        await scroll("completed")
        // Show completed in the Inbox, a Group and a label: switched on and off, then on, scrolled to the foot, and off
        // (brief 211: each under a second of main-thread work).
        var withCompleted: [(String, SidebarItem)] = [("inbox", .inbox)]
        if let group { withCompleted.append(("group", .project(group.id))) }
        if let label { withCompleted.append(("label", .label(label.id))) }
        for (name, item) in withCompleted {
            driver.send(.open(item))
            await pause(1.5)
            await step("show completed on \(name)", window: 2) { driver.send(.showCompleted(true)) }
            await pause(1)
            await step("show completed off \(name)", window: 2) { driver.send(.showCompleted(false)) }
            await pause(1)
            await step("show completed on again \(name)", window: 2) { driver.send(.showCompleted(true)) }
            await pause(1)
            await scroll("\(name) with completed")
            await step("show completed off after the foot \(name)", window: 2) { driver.send(.showCompleted(false)) }
            await pause(1)
        }
        // A search typed letter by letter (Browse on the iPhone, the sidebar's field on the Mac).
        #if os(iOS)
        driver.send(.browse)
        await pause(1.5)
        #endif
        var typed = ""
        for letter in "grown task 12" {
            typed.append(letter)
            let text = typed
            await step("search \(typed.replacingOccurrences(of: " ", with: "+"))", window: 0.6) { driver.send(.search(text)) }
        }
        await pause(1)
        await step("search results settled", window: 1) {}
        driver.send(.search(""))
        await pause(1)
        // Quick add saved, a task completed and undone, on Today.
        driver.send(.open(.today))
        await pause(1.5)
        let run = Int(Date().timeIntervalSince1970) % 100_000
        for n in 1...3 {
            let title = "Probe \(run) \(n)"
            await step("add task \(n)", window: 1.5) { driver.send(.addTask("\(title) today")) }
            await pause(0.8)
            await step("check off \(n)", window: 1.5) { driver.send(.complete(title)) }
            await pause(1.5)
            await step("undo \(n)", window: 1.5) { driver.send(.undo(title)) }
            await pause(0.8)
        }
        // The work behind the lists, timed where it runs.
        timeServices(context)
        driver.send(.open(.today))
        await pause(3)
        await rest("today", 30)
        memory("at rest")
    }

    /// The work that follows a change, timed where it runs, on the main thread but for the last: the sidebar's counts, the widgets'
    /// snapshot, the share sheet's lists, Spotlight's list (its fetch and fingerprints; the index itself is the system's), what the
    /// reminders and the icon's number read and plan (nothing is handed to the system: the real app's reminders live there), the copy for
    /// Claude; and the daily backup's snapshot (a context of its own; built and encoded here, never written). The first time of each is
    /// told too: what the next change costs, with nothing of it in hand.
    static func timeServices(_ context: ModelContext) {
        func time(_ name: String, _ work: () throws -> Void) {
            var times: [Double] = []
            for _ in 0..<5 {
                let t0 = CACurrentMediaTime()
                try? work()
                times.append((CACurrentMediaTime() - t0) * 1000)
            }
            say(String(format: "time %@ first %.1f best %.1f worst %.1f", name, times[0], times.min() ?? 0, times.max() ?? 0))
        }
        time("sidebar-counts") {
            let model = SidebarCountsModel()
            model.start(context, labels: true)
        }
        time("widget-snapshot") {
            _ = try WidgetSnapshotBuilder.build(from: context, shared: [], themeID: "probe", weekStart: 1)
        }
        time("share-lists") {
            _ = try context.fetch(FetchDescriptor<Project>()).map(\.name)
            _ = try context.fetch(FetchDescriptor<TaskLabel>()).map(\.name)
        }
        time("spotlight-list") {
            let tasks = SpotlightSync.indexable(try IntentActions.openTopLevelTasks(in: context), now: Date())
            _ = tasks.map { SpotlightRecord($0).fingerprint }
        }
        let now = Date()
        var items: [NotificationPlan.Item] = []
        time("reminders-read") {
            let dated = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted == false && ($0.dueDate != nil || $0.reminderDate != nil) })
            items = try context.fetch(dated).map { NotificationPlan.Item($0, now: now) }
        }
        time("reminders-number") {
            _ = BadgePlan.make(tasks: NotificationPlan.todayItems(own: items, shared: []), now: now, includingOverdue: true)
        }
        time("reminders-plan") {
            _ = NotificationScheduler.reminderPlan(tasks: items, settings: .init(remindersOn: true, everyTimedTask: true), now: now)
        }
        #if os(macOS)
        var number = 0
        time("dock-number") {
            number += 1
            NSApp.dockTile.badgeLabel = String(number)
        }
        time("dock-number-again") { NSApp.dockTile.badgeLabel = String(number) }
        NSApp.dockTile.badgeLabel = nil
        #endif
        time("claude-copy") {
            _ = try ClaudeExport.copy(from: ClaudeToolHandler(context: context, rule: ClaudeAccessRule(mode: .allExceptHidden), mayOrganize: false))
        }
        let container = context.container
        time("backup-snapshot") {
            let snapshot = try SnapshotBuilder.build(from: ModelContext(container), deviceName: "probe")
            _ = try snapshot.jsonData()
        }
    }

    private static func name(_ text: String) -> String { text.replacingOccurrences(of: " ", with: "_") }

    fileprivate static func step(_ label: String, window: Double = 1.2, _ action: () -> Void) async {
        let ticker = Ticker()
        #if os(iOS)
        ProbeMarker.flip()
        #endif
        let t0 = CACurrentMediaTime()
        action()
        ticker.start()
        await pause(window)
        ticker.stop()
        // One more turn, so a run that ended as this one began (the new screen built in the turn that resumed it) is
        // counted: a run is counted when it ends.
        await pause(0.02)
        // The answering frame: the first after the step's longest main-thread run (SwiftUI may build the new screen a
        // turn after the change, so the very first tick can come before it).
        let all = ResponseProbe.work(from: t0, to: t0 + window)
        let built = ResponseProbe.longestRunEnd(from: t0, to: t0 + window) ?? t0
        let first = ticker.ticks.first(where: { $0.at >= built }) ?? ticker.ticks.first ?? (t0, t0)
        let toFrame = ResponseProbe.work(from: t0, to: first.at)
        say("runs \(name(label)) " + ResponseProbe.spans(from: t0, to: t0 + 0.6))
        say(String(format: "step %@ frame %.0f work %.0f busy %.0f longest %.0f worst %.0f slow %d", name(label),
                   // A tick that comes late carries a target already past: the frame is then no sooner than the tick.
                   (max(first.target, first.at) - t0) * 1000, toFrame.busy * 1000, all.busy * 1000, all.longest * 1000,
                   ticker.worstGap * 1000, ticker.slowGaps))
    }

    /// Scrolls the screen on top from its top to its bottom at a thumb's flick speed, one step a frame.
    private static func scroll(_ label: String) async {
        guard let view = ScrollTarget.front() else { return say("scroll \(name(label)) none") }
        let (top, bottom) = view.range
        view.offset = top
        await pause(0.3)
        guard bottom - top > 1 else {
            return say(String(format: "scroll %@ fits content %.0f", name(label), bottom - top))
        }
        let ticker = Ticker()
        let speed: CGFloat = 1600 // points a second
        let t0 = CACurrentMediaTime()
        var last = t0
        var atEndSince: CFTimeInterval?
        ticker.onTick = { now in
            // The content can grow as rows are built (a lazy list measures as it goes, Completed fetches more at its
            // end): read the end again each frame, and stop only after a second and a half at the end with no growth.
            let end = view.range.1
            let y = min(end, view.offset + speed * CGFloat(now - last))
            last = now
            view.offset = y
            if y < end { atEndSince = nil } else if atEndSince == nil { atEndSince = now }
            return now - (atEndSince ?? now) < 1.5 && now - t0 < 180
        }
        ticker.start()
        while ticker.isRunning { await pause(0.05) }
        let t1 = CACurrentMediaTime()
        let all = ResponseProbe.work(from: t0, to: t1)
        say(String(format: "scroll %@ points %.0f ms %.0f busy %.0f longest %.0f worst %.0f slow %d", name(label),
                   view.range.1 - top, (t1 - t0) * 1000, all.busy * 1000, all.longest * 1000, ticker.worstGap * 1000,
                   ticker.slowGaps))
    }

    fileprivate static func rest(_ label: String, _ seconds: Double) async {
        let wakes = ResponseProbe.wakes
        let t0 = CACurrentMediaTime()
        await pause(seconds)
        let t1 = CACurrentMediaTime()
        let all = ResponseProbe.work(from: t0, to: t1)
        say(String(format: "rest %@ %.0fs busy %.0f longest %.0f runs %d wakes %d", name(label), t1 - t0,
                   all.busy * 1000, all.longest * 1000, all.count, ResponseProbe.wakes - wakes))
    }

    fileprivate static func memory(_ label: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let mb = result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
        say(String(format: "memory %@ %.1f MB", name(label), mb))
    }

    /// A display link for one step: when each frame came, and the longest gap between two.
    fileprivate final class Ticker: NSObject {
        private var link: CADisplayLink?
        private(set) var ticks: [(at: CFTimeInterval, target: CFTimeInterval)] = []
        var onTick: ((CFTimeInterval) -> Bool)?
        var isRunning: Bool { link != nil }

        var worstGap: Double { zip(ticks, ticks.dropFirst()).map { $1.at - $0.at }.max() ?? 0 }
        var slowGaps: Int { zip(ticks, ticks.dropFirst()).filter { $1.at - $0.at > 0.032 }.count }

        @MainActor
        func start() {
            #if os(iOS)
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            #else
            guard let screen = NSScreen.main else { return }
            let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
            #endif
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = CACurrentMediaTime()
            ticks.append((now, link.targetTimestamp))
            if let onTick, !onTick(now) { stop() }
        }
    }

    /// The front screen's scrolling list, on either system: its offset and the range it can scroll through.
    @MainActor
    private final class ScrollTarget {
        #if os(iOS)
        private let view: UIScrollView
        init(_ view: UIScrollView) { self.view = view }
        var range: (CGFloat, CGFloat) {
            let top = -view.adjustedContentInset.top
            return (top, max(top, view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height))
        }
        var offset: CGFloat {
            get { view.contentOffset.y }
            set { view.contentOffset = CGPoint(x: view.contentOffset.x, y: newValue) }
        }

        /// In the frontmost presented controller, the last one (drawn on top) that starts at the window's leading
        /// edge and spans it.
        static func front() -> ScrollTarget? {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            guard let window = windows.first(where: \.isKeyWindow) ?? windows.first,
                  var controller = window.rootViewController else { return nil }
            while let next = controller.presentedViewController, !next.isBeingDismissed { controller = next }
            var found: UIScrollView?
            func visit(_ view: UIView) {
                if view.isHidden || view.alpha < 0.01 { return }
                if let scroll = view as? UIScrollView, scroll.bounds.height > 200 {
                    let frame = scroll.convert(scroll.bounds, to: window)
                    if abs(frame.minX) < 2, frame.width > window.bounds.width * 0.8 { found = scroll }
                }
                view.subviews.forEach(visit)
            }
            visit(controller.view)
            return found.map(ScrollTarget.init)
        }
        #else
        private let view: NSScrollView
        init(_ view: NSScrollView) { self.view = view }
        var range: (CGFloat, CGFloat) {
            let insets = view.contentInsets
            let document = view.documentView?.frame.height ?? 0
            let top = -insets.top
            return (top, max(top, document + insets.bottom - view.contentView.bounds.height))
        }
        var offset: CGFloat {
            get { view.contentView.bounds.origin.y }
            set {
                view.contentView.scroll(to: NSPoint(x: view.contentView.bounds.origin.x, y: newValue))
                view.reflectScrolledClipView(view.contentView)
            }
        }

        /// The detail column's list: the widest scroll view of the main window (the sidebar's is narrower).
        static func front() -> ScrollTarget? {
            guard let window = MacWindowKeeper.shared.mainWindow, let root = window.contentView?.superview ?? window.contentView
            else { return nil }
            var best: NSScrollView?
            var seen: [String] = []
            func visit(_ view: NSView) {
                if view.isHidden { return }
                if let scroll = view as? NSScrollView {
                    seen.append("\(type(of: scroll)) \(Int(scroll.frame.width))x\(Int(scroll.frame.height))")
                    if scroll.frame.height > 200, scroll.frame.width > (best?.frame.width ?? 0) { best = scroll }
                }
                view.subviews.forEach(visit)
            }
            visit(root)
            if best == nil { ResponseAutopilot.say("scroll views: \(seen.joined(separator: ", "))") }
            return best.map(ScrollTarget.init)
        }
        #endif
    }
}

#if os(macOS)
/// Brief 193: the red button and the Dock, timed (`-autopilotPlan close`). Each close calls the window's
/// `performClose`, the road the red button's click takes, and each return `MacWindowKeeper.reopen`, the road a Dock click
/// takes (`SyncAppDelegate.applicationShouldHandleReopen`). Lines:
/// `close <n> call <ms> offscreen <ms> work <ms> busy <ms> longest <ms> runs <n> phase <ms>` and the same for `reopen`:
/// - `call`: how long `performClose` (or `reopen`) itself held the main thread;
/// - `offscreen`: from the call to the window leaving the screen (or arriving on it), as the window server lists it
///   (`CGWindowListCopyWindowInfo`, polled every half millisecond from another thread: on screen and not transparent);
/// - `work`: the main thread's work from the call until then; `busy` and `longest`: its work, and its longest run, in
///   the 1.5 s after the call;
/// - `phase`: from the call to SwiftUI's scene phase reaching background (or active), as `MacWindowKeeper` hears it.
@MainActor
enum MacWindowSteps {
    static func run(times: Int) async {
        let activate = UserDefaults.standard.bool(forKey: "autopilotActivate")
        for n in 1...times {
            let previous = NSWorkspace.shared.frontmostApplication
            if activate {
                NSApp.activate()
                await ResponseAutopilot.pause(0.6)
            }
            await measure("close", n, expectOnScreen: false) {
                MacWindowKeeper.shared.mainWindow?.performClose(nil)
            }
            await ResponseAutopilot.pause(1.5)
            await measure("reopen", n, expectOnScreen: true) {
                MacWindowKeeper.shared.reopen()
            }
            if activate, let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previous.activate()
            }
            await ResponseAutopilot.pause(1.5)
        }
        ResponseAutopilot.memory("after closes")
        await ResponseAutopilot.rest("closed and back", 10)
    }

    private static func measure(_ name: String, _ n: Int, expectOnScreen: Bool, _ action: () -> Void) async {
        guard let window = MacWindowKeeper.shared.mainWindow else { return ResponseAutopilot.say("\(name) \(n) no window") }
        let watch = OnScreenWatch(windowNumber: window.windowNumber, until: expectOnScreen)
        watch.start()
        let phaseBefore = MacWindowKeeper.shared.phaseChanges.count
        let t0 = CACurrentMediaTime()
        action()
        let t1 = CACurrentMediaTime()
        await ResponseAutopilot.pause(1.5)
        watch.stop()
        let seen = watch.seenAt ?? .nan
        let toScreen = seen.isNaN ? (busy: Double.nan, longest: Double.nan, count: 0) : ResponseProbe.work(from: t0, to: seen)
        let all = ResponseProbe.work(from: t0, to: t0 + 1.5)
        let phase = MacWindowKeeper.shared.phaseChanges.dropFirst(phaseBefore).first.map { ($0 - t0) * 1000 } ?? .nan
        ResponseAutopilot.say(String(format: "%@ %d call %.1f offscreen %.1f work %.1f busy %.1f longest %.1f runs %d phase %.1f",
                                     name, n, (t1 - t0) * 1000, (seen - t0) * 1000, toScreen.busy * 1000,
                                     all.busy * 1000, all.longest * 1000, all.count, phase))
    }

    /// Polls the window server from a thread of its own until the window is (or is no longer) on screen.
    private final class OnScreenWatch: @unchecked Sendable {
        private let number: CGWindowID
        private let until: Bool
        private let lock = NSLock()
        private var stopped = false
        private var seen: CFTimeInterval?

        init(windowNumber: Int, until onScreen: Bool) {
            number = CGWindowID(windowNumber)
            until = onScreen
        }

        var seenAt: CFTimeInterval? { lock.withLock { seen } }

        func start() {
            let thread = Thread { [self] in
                while !lock.withLock({ stopped || seen != nil }) {
                    if isOnScreen() == until { lock.withLock { seen = CACurrentMediaTime() } }
                    usleep(500)
                }
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }

        func stop() { lock.withLock { stopped = true } }

        /// On screen and not see-through: what a person sees (a window made transparent before it is ordered out has
        /// left the screen for the eye, though the window server still lists it).
        private func isOnScreen() -> Bool {
            let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], number) as? [[String: Any]] ?? []
            guard let window = list.first, (window[kCGWindowIsOnscreen as String] as? Bool) == true else { return false }
            return ((window[kCGWindowAlpha as String] as? Double) ?? 1) > 0.01
        }
    }
}

/// The Mac's autopilot hooks (brief 193), on the sidebar shell: a list chosen as the sidebar's row chooses it, and the
/// sidebar's search field's text set as typing sets it.
struct MacProbeHooks: ViewModifier {
    @Binding var selection: SidebarItem?
    let search: SidebarSearch
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content
            .onChange(of: ProbeDriver.shared.order) { _, order in
                switch order?.command {
                case .open(let item)?: selection = item
                case .search(let text)?: search.text = text
                case .addTask(let line)?: ProbeDriver.add(line, in: context)
                case .complete(let title)?: ProbeDriver.complete(title, in: context)
                case .undo(let title)?: ProbeDriver.undo(title, in: context)
                default: break
                }
            }
            .onAppear { ProbeDriver.shared.modelContext = context }
    }
}
#endif

/// The autopilot's orders to the shells (`MobileShell`, the Mac's `SplitContent` through `MacProbeHooks`), Settings
/// (`SettingsHome`) and the lists (`TaskListView`), which carry them out through their own state, as a tap would.
@MainActor @Observable
final class ProbeDriver {
    static let shared = ProbeDriver()

    enum Command: Equatable {
        case tab(MobileTab), openSettings, closeSettings, push(SettingsPage), back, addTask(String), complete(String)
        /// Brief 193: a list as its sidebar row (Mac) or Browse's row (iPhone) opens it; Browse (iPhone); Show
        /// completed in the list on show; the search field's text; a completion undone.
        case open(SidebarItem), browse, showCompleted(Bool), search(String), undo(String)
    }

    struct Order: Equatable {
        let serial: Int
        let command: Command
    }

    private(set) var order: Order?
    /// The list the "+" would add to, as the shell last saw it (`popouts.listContext`).
    @ObservationIgnored var contextReader: () -> String = { "?" }
    var context: String { contextReader() }
    /// The window's model context, for the plans that read the store (`storeTour`).
    @ObservationIgnored var modelContext: ModelContext?

    func send(_ command: Command) {
        order = Order(serial: (order?.serial ?? 0) + 1, command: command)
    }

    /// As quick add's Add saves a line.
    static func add(_ line: String, in context: ModelContext) {
        let parsed = QuickAddParser(now: .now, weekStart: Preferences.weekStartWeekday()).parse(line)
        _ = try? TaskActions.create(from: parsed, defaultProject: nil, defaultLabel: nil, in: context)
    }

    /// As a row's check does.
    static func complete(_ title: String, in context: ModelContext) {
        if let task = task(title, completed: false, in: context) {
            withAnimation(HITMotion.standard) { TaskActions.toggleCompletion(task, in: context) }
        }
    }

    /// As the toast's Undo does: the completed task opened again.
    static func undo(_ title: String, in context: ModelContext) {
        if let task = task(title, completed: true, in: context) {
            withAnimation(HITMotion.standard) { TaskActions.toggleCompletion(task, in: context) }
        }
    }

    #if os(iOS)
    /// Types into the screen's text field (Browse's search) as the keyboard does: the letters added since the last
    /// call, or the field emptied and `text` typed afresh.
    static func type(_ text: String) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var field: UITextField?
        func visit(_ view: UIView) {
            if field != nil || view.isHidden || view.alpha < 0.01 { return }
            if let found = view as? UITextField { field = found; return }
            view.subviews.forEach(visit)
        }
        windows.filter { !$0.isHidden }.forEach(visit)
        guard let field else { return }
        if !field.isFirstResponder { field.becomeFirstResponder() }
        let current = field.text ?? ""
        if !current.isEmpty, text.hasPrefix(current) {
            field.insertText(String(text.dropFirst(current.count)))
            return
        }
        while !(field.text ?? "").isEmpty { field.deleteBackward() }
        if text.isEmpty { field.resignFirstResponder() } else { field.insertText(text) }
    }
    #endif

    private static func task(_ title: String, completed: Bool, in context: ModelContext) -> TaskItem? {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title && $0.isCompleted == completed })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}
#endif
