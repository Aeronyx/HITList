#if os(iOS)
import Foundation
import Observation
import SwiftData
import UIKit
import HITListCore

/// Tasks on the Lock Screen, in the Dynamic Island and in StandBy (brief 236): puts one there from its menu, keeps it in step
/// with its task, and takes it away when that is done, deleted or rolls on.
///
/// - **iOS is the only memory** of what is shown (`LiveTaskScreen.entries`): a person swipes a card away and nothing is told.
///   What is kept is which tasks have already appeared by themselves (`plannedKey`), so that one swiped away does not come back.
/// - **It looks** when the widgets' snapshot does (`WidgetSnapshotWriter.onLook`: a save, an import, the app coming forward, a
///   new day, the theme), when the app is woken in the background (`WidgetRefresh.settle`), and at a tap on the card's own check
///   (`WidgetIntentRoad.deliver`). With nothing on the Lock Screen a look is one question to iOS.
/// - **At its time a card turns red without the app**: `ContentState.changesAt`.
/// - iOS lets an app begin a card only while it is in front, but change and end one at any time.
@MainActor
@Observable
final class LiveTaskCenter {
    /// Nil where this launch may show nothing: a test host, and a side store on a real device (`mayRun`).
    private(set) static var shared: LiveTaskCenter?

    /// From `HITListApp.init`. It asks iOS nothing yet: the first look comes with the app's first activation, or with whatever
    /// woke it.
    static func start(container: ModelContainer) {
        guard shared == nil, mayRun(ownsDeviceState: ModelContainerFactory.ownsDeviceState,
                                    hostsTests: ModelContainerFactory.hostsTests) else { return }
        let center = LiveTaskCenter(container: container, screen: SystemLiveTaskScreen())
        shared = center
        WidgetSnapshotWriter.shared.onLook = { [weak center] in Task { await center?.look() } }
    }

    /// The Lock Screen is the device's, as its reminders and its badge are, so only the real store's own launch puts anything
    /// there. A simulator is nobody's: a side store may too, which is how the screen tests see it.
    static func mayRun(ownsDeviceState: Bool, hostsTests: Bool) -> Bool {
        #if targetEnvironment(simulator)
        !hostsTests
        #else
        ownsDeviceState && !hostsTests
        #endif
    }

    /// The tasks on the Lock Screen as of the last look, for the menus: a row's menu is kept by SwiftUI from one opening to the
    /// next, and changes only with what it observes. It can't be out of date for long: a card is swiped away with HITList out of
    /// sight, and it looks again as it comes back.
    private(set) var shown: Set<UUID> = []

    private let container: ModelContainer
    private let screen: LiveTaskScreen
    private let defaults: UserDefaults
    private let clock: () -> Date
    private let isInFront: () -> Bool
    private let themeID: () -> String
    /// Settings → Reminders → "Show on the Lock Screen first", under that page's master switch.
    private let appearByThemselves: () -> Bool

    init(container: ModelContainer, screen: LiveTaskScreen, defaults: UserDefaults = AppGroup.defaults,
         clock: @escaping () -> Date = Date.init,
         isInFront: @escaping () -> Bool = { UIApplication.shared.applicationState != .background },
         themeID: @escaping () -> String = { ThemeStore.shared.palette.id },
         appearByThemselves: @escaping () -> Bool = { NotificationScheduler.isEnabled && Preferences.isLockScreenFirstOn }) {
        self.container = container
        self.screen = screen
        self.defaults = defaults
        self.clock = clock
        self.isInFront = isInFront
        self.themeID = themeID
        self.appearByThemselves = appearByThemselves
    }

    // MARK: From a task's menu

    private func isShown(_ taskID: UUID) -> Bool {
        screen.entries.contains { $0.taskID == taskID && $0.phase == .shown }
    }

    func show(_ taskID: UUID) async throws(LiveTaskRefusal) {
        try await inTurn {
            let answer = await self.put(taskID)
            self.readShown()
            return answer
        }.get()
    }

    func remove(_ taskID: UUID) async {
        await inTurn {
            for entry in self.screen.entries where entry.taskID == taskID { await self.screen.end(entry.id, last: nil, until: nil) }
            // The toast's Undo: what was to appear by itself before it was shown by hand still does. Asked for now: the iPhone may be put
            // away next, and nothing looks again before the task's time.
            if let was = self.replaced.removeValue(forKey: taskID), let due = was.due, self.clock().timeIntervalSince(was.at) < Self.undoLasts {
                self.forget(taskID, due: due)
                await self.plan()
            }
            self.readShown()
        }
    }

    private func put(_ taskID: UUID) async -> Result<Void, LiveTaskRefusal> {
        guard screen.isAllowed else { return .failure(.switchedOff) }
        guard let task = task(taskID), LiveTaskRules.canShow(task), !isShown(taskID) else { return .success(()) }
        let now = clock()
        let state = LiveTaskRules.state(of: task, themeID: themeID(), now: now)
        // One that iOS has ended may still lie there, and one planned for later is this one's.
        for entry in screen.entries where entry.taskID == taskID {
            if entry.phase == .planned { replaced[taskID] = Left(due: entry.attributes.plannedFor, at: now) }
            await cancel(entry)
        }
        do throws(LiveTaskRefusal) {
            do throws(LiveTaskRefusal) {
                try screen.start(LiveTaskAttributes(taskID: taskID), state, appearsAt: nil)
            } catch .full {
                // What waits to appear by itself counts as well: the furthest of them gives its place to what is asked for now.
                guard let furthest = screen.entries.filter({ $0.phase == .planned })
                    .max(by: { ($0.state.due ?? .distantPast) < ($1.state.due ?? .distantPast) }) else { throw .full }
                await cancel(furthest)
                try screen.start(LiveTaskAttributes(taskID: taskID), state, appearsAt: nil)
            }
            // Put there and taken off by hand, it does not come back by itself.
            if let due = task.dueDate { remember(taskID, due: due, now: now) }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    // MARK: In step with the store

    @ObservationIgnored private var lastTurn: Task<Void, Never>?

    /// One thing after the other: each of them waits for iOS in the middle, and the next would act on what is about to change.
    private func inTurn<T: Sendable>(_ work: @escaping @MainActor () async -> T) async -> T {
        let before = lastTurn
        let mine = Task { @MainActor in
            await before?.value
            return await work()
        }
        lastTurn = Task { _ = await mine.value }
        return await mine.value
    }

    /// Brings every card in line with its task, then plans what appears by itself. `tapped`: the task whose check on the card was
    /// just tapped, and which the app has completed since (`WidgetIntentRoad.deliver`): it shows its check before it goes, also
    /// when it repeats.
    func look(tapped: UUID? = nil) async {
        await inTurn {
            // Without its store the app knows no task, and every card would be of one that is gone.
            guard !ModelContainerFactory.isRunningInMemory else { return }
            let entries = self.screen.entries
            // Most people's every look: nothing there, nothing to come.
            if !entries.isEmpty || !self.left.isEmpty || self.appearByThemselves() {
                await self.follow(entries, tapped: tapped)
                await self.bringBack()
                await self.plan()
                self.readShown()
            } else if !self.shown.isEmpty {
                self.shown = []
            }
        }
    }

    private func readShown() {
        let now = Set(screen.entries.filter { $0.phase == .shown }.map(\.taskID))
        if now != shown { shown = now }
    }

    /// How long a done task still shows its check.
    static let farewell: TimeInterval = 4

    private func follow(_ entries: [LiveTaskEntry], tapped: UUID?) async {
        let now = clock()
        for entry in entries {
            let task = task(entry.taskID)
            let change = LiveTaskRules.change(of: entry, task: task, themeID: themeID(), now: now)
            guard entry.phase != .over else {
                await tidy(entry, change, now: now)
                continue
            }
            switch change {
            case .keep: break
            case .update(let state): await screen.update(entry.id, to: state)
            case .done(let last):
                // A repeating task that moved on may have been checked off or only moved: it shows a check it is sure of.
                let isChecked = task?.isCompleted == true || tapped == entry.taskID
                left[entry.taskID] = Left(due: entry.state.due, at: now)
                await screen.end(entry.id, last: isChecked ? last : nil, until: isChecked ? now.addingTimeInterval(Self.farewell) : nil)
            case .gone: await cancel(entry)
            }
        }
    }

    /// iOS ends a card after eight hours and leaves it there for up to four more. It can't be changed any longer, only taken away,
    /// and it is as soon as what it says is no longer so.
    private func tidy(_ entry: LiveTaskEntry, _ change: LiveTaskRules.Change, now: Date) async {
        switch change {
        case .keep: return
        case .update(let state): guard state.title != entry.state.title || state.due != entry.state.due else { return }
        case .done: left[entry.taskID] = Left(due: entry.state.due, at: now)
        case .gone: break
        }
        await cancel(entry)
    }

    // MARK: Undo

    /// What left because its task was done, for as long as an Undo may still come: the toast's five seconds and some.
    private struct Left {
        let due: Date?
        let at: Date
    }
    @ObservationIgnored private var left: [UUID: Left] = [:]
    /// What was still to appear by itself when its task was shown by hand.
    @ObservationIgnored private var replaced: [UUID: Left] = [:]
    static let undoLasts: TimeInterval = 60

    /// A completion undone puts its card back too.
    private func bringBack() async {
        let now = clock()
        left = left.filter { now.timeIntervalSince($0.value.at) < Self.undoLasts }
        guard isInFront() else { return }
        for (id, was) in left {
            guard let task = task(id), !task.isCompleted, task.dueDate == was.due else { continue }
            left[id] = nil
            _ = await put(id)
        }
    }

    // MARK: By itself

    static let plannedKey = "liveTask.planned"

    private func plan() async {
        let planned = screen.entries.filter { $0.phase == .planned }
        guard appearByThemselves(), screen.isAllowed else {
            for entry in planned { await cancel(entry) }
            return
        }
        guard isInFront() else { return }
        let now = clock()
        // One that came by itself and was swiped away takes nobody's place.
        let there = Set(screen.entries.filter { $0.phase != .over }.map(\.taskID))
        let next = LiveTaskRules.next(tasksWithATime(after: now).filter { task in
            there.contains(task.id) || !(task.dueDate.map { hasAppeared(task.id, due: $0) } ?? false)
        }, now: now)
        // A sooner task takes the place of one further off.
        for entry in planned where !next.contains(where: { $0.id == entry.taskID }) { await cancel(entry) }
        for task in next {
            guard let due = task.dueDate, !hasAppeared(task.id, due: due) else { continue }
            let appearance = LiveTaskRules.appearance(before: due)
            let appearsAt = appearance > now ? appearance : nil // less than an hour to go: now, and iOS asks for no alert
            guard !isShown(task.id) else { continue }
            let state = LiveTaskRules.state(of: task, themeID: themeID(), now: appearsAt ?? now)
            do throws(LiveTaskRefusal) {
                try screen.start(LiveTaskAttributes(taskID: task.id, plannedFor: due), state, appearsAt: appearsAt)
                remember(task.id, due: due, now: now)
            } catch {
                break // full, or not now: the next look tries again
            }
        }
    }

    /// Takes one off at once. One still to appear may then be planned anew.
    private func cancel(_ entry: LiveTaskEntry) async {
        await screen.end(entry.id, last: nil, until: nil)
        if entry.phase == .planned, let due = entry.attributes.plannedFor { forget(entry.taskID, due: due) }
    }

    private static func key(_ id: UUID, _ due: Date) -> String { "\(id.uuidString)@\(Int(due.timeIntervalSince1970))" }

    private func hasAppeared(_ id: UUID, due: Date) -> Bool {
        (defaults.stringArray(forKey: Self.plannedKey) ?? []).contains(Self.key(id, due))
    }

    private func remember(_ id: UUID, due: Date, now: Date) {
        var keys = (defaults.stringArray(forKey: Self.plannedKey) ?? []).filter { key in
            // One whose time passed a day ago can't be planned again.
            key.split(separator: "@").last.flatMap { Double($0) }.map { $0 > now.timeIntervalSince1970 - 86_400 } ?? false
        }
        let key = Self.key(id, due)
        if !keys.contains(key) { keys.append(key) }
        defaults.set(keys, forKey: Self.plannedKey)
    }

    private func forget(_ id: UUID, due: Date) {
        defaults.set((defaults.stringArray(forKey: Self.plannedKey) ?? []).filter { $0 != Self.key(id, due) }, forKey: Self.plannedKey)
    }

    // MARK: The store

    private func task(_ id: UUID) -> TaskItem? {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? container.mainContext.fetch(descriptor).first
    }

    private func tasksWithATime(after now: Date) -> [TaskItem] {
        let last = now.addingTimeInterval(LiveTaskRules.horizon + LiveTaskRules.lead)
        let never = Date.distantFuture
        // Two predicates, so neither takes the compiler long.
        let isAhead = #Predicate<TaskItem> { task in (task.dueDate ?? never) > now && (task.dueDate ?? never) <= last }
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { task in
            !task.isCompleted && task.hasDueTime && isAhead.evaluate(task)
        })
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }
}
#endif
