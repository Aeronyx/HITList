import Foundation
import SwiftUI
import TipKit
import OSLog
import SwiftData

/// The first-run tips (brief 52): one short tip at the moment it helps, each shown once, instead of a tour
/// (HIG, Onboarding: "teach by doing"). TipKit keeps what was shown; Settings → About → Show tips again
/// brings them all back.
///
/// Where each one attaches (`hitTip`, `quickAddTips`):
/// - `quickAddSyntax`, `keepAsText`: the quick-add card's title field, in that order (`quickAddTips`);
///   the second waits until a highlight has appeared in a card.
/// - `browse`: Browse's button in the iPhone's bar (`MobileTabBar`), on every page but Browse itself.
/// - `flipboardPlace`: over Today's button in that bar, which has the Flipboard behind it (`BehindTodayTip`), after `browse` (round 46). Not at
///   the Flipboard's own button at the top left: the system's bar shows no tip, and that button speaks for itself.
/// - `flipboard`: the Flipboard's first switch; `switchesStay` there instead for someone whose switches came from
///   before Switchboards (brief 72: `FlipboardTips`).
/// - `boardAddTask`: today's "Add task" on the Upcoming board (Mac, full-width iPad).
/// - `reviewSwipe`: inline on Review Inbox's card on iPhone (brief 60); gone after the first swipe.
/// - `calendarInToday`: over the top of Today's list while calendar events are off (brief 136,
///   `calendarInTodayTip`): where the switch is. It floats, never pushing a row, and asks no permission. On the
///   iPhone it comes after the two before, so that there is one tip at a time (`HITTips.isNext`).
///
/// A tip never takes a friend's first tap (brief 56): on iPhone a popover tip closes on the first tap
/// outside it and that tap goes nowhere. So the quick-add tips sit inside the card, inline (`quickAddTips`), the one that tells
/// of a touch on the bar floats over it (`flipboardPlace`), and the popover tips (`browse`, `boardAddTask`, `flipboard`) wait until
/// the person has settled in (`HITTip.settled`, `TipSettling`: back in the app after their first task, or any later launch), never
/// popping up on a first screen or the moment something lands.
enum HITTipKind: String, CaseIterable, Identifiable {
    case quickAddSyntax, keepAsText, browse, flipboard, boardAddTask, reviewSwipe, switchesStay, calendarInToday, flipboardPlace

    var id: String { rawValue }

    var title: String {
        switch self {
        // Brief 162: at most four words; the message one sentence of at most 90 characters that says what to do,
        // with no symbol to decode (TipsTests holds both).
        case .quickAddSyntax: "Type it naturally"
        case .keepAsText: "Keep words as text"
        case .browse: "Find anything"
        case .flipboard: "Flip it when done"
        case .boardAddTask: "Add to a day"
        case .reviewSwipe: "Swipe to sort"
        case .switchesStay: "Switches stay here"
        case .calendarInToday: "See your calendar here"
        case .flipboardPlace: "Your Flipboard"
        }
    }

    var message: String {
        switch self {
        case .quickAddSyntax: "Try ‘Call mom tomorrow 5pm’ and the date and time fill in as you type."
        case .keepAsText: "Tap a highlighted word, or press Backspace after it, to keep it as text."
        case .browse: "Tap Browse to search, or to open a Group, label or filter."
        case .flipboard: "Flip a switch once you’ve done it; it turns red again when it’s due."
        case .boardAddTask: "Add a task under a day to make it due then, or drag a card to move it."
        case .reviewSwipe: "Swipe right to move a task to Today, or left to delete."
        case .switchesStay: "Turn on Become a task when Overdue to see a red switch in Today."
        case .calendarInToday: "Turn on Calendar in Settings to see the day’s events beside your tasks."
        // (Not "at the top left": the folded Duo has that button at the top of its column.)
        case .flipboardPlace: "Hold Today to open it, or tap its button at the top."
        }
    }

    var symbol: String {
        switch self {
        case .quickAddSyntax: "text.cursor"
        case .keepAsText: "highlighter"
        case .browse: "magnifyingglass"
        case .flipboard: "switch.2"
        case .boardAddTask: "calendar.badge.plus"
        case .reviewSwipe: "hand.draw"
        case .switchesStay, .flipboardPlace: "switch.2"
        case .calendarInToday: "calendar"
        }
    }
}

/// One tip. Its id carries the "Show tips again" generation: generation 0 is the plain name ("browse"),
/// later ones add it ("browse.2"), which TipKit treats as a tip it has never shown.
struct HITTip: Tip {
    let kind: HITTipKind
    let generation: Int

    init(_ kind: HITTipKind, generation: Int = HITTips.generation()) {
        self.kind = kind
        self.generation = generation
    }

    var id: String { generation == 0 ? kind.rawValue : "\(kind.rawValue).\(generation)" }
    var title: Text { Text(kind.title) }
    var message: Text? { Text(kind.message) }
    var image: Image? { Image(systemName: kind.symbol) }

    /// A highlight appeared in a quick-add card (`quickAddTips(hasHighlight:)` donates it).
    static let highlightShown = Tips.Event(id: "highlightShown")

    /// The person has settled in (`TipSettling`; `HITTips.configure` watches for it and donates it).
    /// Never renamed: TipKit keeps its donations under this id.
    static let settled = Tips.Event(id: "settled")

    /// Shows only once the person has settled in, so it never sits on their very first screen.
    var waitsUntilSettled: Bool {
        switch kind {
        case .browse, .boardAddTask, .flipboard, .switchesStay, .calendarInToday, .flipboardPlace: true
        case .quickAddSyntax, .keepAsText, .reviewSwipe: false
        }
    }

    var rules: [Rule] {
        if kind == .keepAsText {
            #Rule(Self.highlightShown) { $0.donations.count > 0 }
        } else if waitsUntilSettled {
            #Rule(Self.settled) { $0.donations.count > 0 }
        } else {
            [Rule]()
        }
    }

    var options: [any TipOption] {
        Tips.MaxDisplayCount(1)
    }
}

/// Configuring TipKit and bringing the tips back.
@MainActor
enum HITTips {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "tips")
    private static var configured = false

    /// Called once in `HITListApp.init`, after the store name is settled. Never under tests or with
    /// `-hideTips` (screenshots that should show no tip). A Debug side-store run keeps its tips apart
    /// (`datastoreFolderName`), since every build on a Mac shares one container. `-showAllTips` (Debug)
    /// shows every tip whatever its rules, for screenshots.
    static func configure(storeName: String = ModelContainerFactory.storeName) {
        guard !configured, shouldConfigure() else { return }
        configured = true
        var options: [Tips.ConfigurationOption] = [.displayFrequency(.immediate)]
        if let folder = datastoreFolderName(storeName: storeName) {
            let url = URL.applicationSupportDirectory.appending(path: folder, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            options.append(.datastoreLocation(.url(url)))
        }
        if showsAllForTesting() { Tips.showAllTipsForTesting() }
        do {
            try Tips.configure(options)
        } catch {
            log.error("TipKit not configured: \(error.localizedDescription, privacy: .public)")
            return
        }
        settleWhenReady(storeName: storeName)
    }

    // MARK: One at a time

    private static var onThePhone: (generation: Int, group: TipGroup)?

    /// On the iPhone three tips wait for the same moment: Browse's and the Flipboard's over the bar, and the Calendar's over Today's list.
    /// One at a time, in this order (until 1.0.0 a second launch showed two at once): whether it is `kind`'s turn. Made anew by Show tips
    /// again.
    static func isNext(_ kind: HITTipKind) -> Bool {
        guard configured else { return false }
        // Every tip whatever its rules: TipKit then never counts Browse's as gone.
        if showsAllForTesting() { return kind == .calendarInToday }
        let generation = generation()
        if onThePhone?.generation != generation {
            onThePhone = (generation, TipGroup(.ordered) {
                HITTip(.browse, generation: generation)
                HITTip(.flipboardPlace, generation: generation)
                HITTip(.calendarInToday, generation: generation)
            })
        }
        return (onThePhone?.group.currentTip as? HITTip)?.kind == kind
    }

    private static var used: Set<String> = []

    /// What a tip speaks of has been used: nobody needs telling any more. Written down after the press that used it, which waits for nothing,
    /// and once a launch: it may be the hundredth.
    static func wasUsed(_ kind: HITTipKind) {
        let tip = HITTip(kind)
        guard used.insert(tip.id).inserted else { return }
        Task { tip.invalidate(reason: .actionPerformed) }
    }

    // MARK: Settled in (brief 56)

    /// This store had been opened before this launch (`recordLaunch`); false where the tips are off.
    private(set) static var isLaterLaunch = false
    private static var settling = TipSettling()
    private static var observers: [NSObjectProtocol] = []

    /// Watches for the moments `TipSettling` counts: a save that adds a task (quick add, the board, Siri, a
    /// Shortcut: every one saves through a `ModelContext`) and the app coming back to the foreground.
    private static func settleWhenReady(storeName: String) {
        isLaterLaunch = recordLaunch(storeName: storeName)
        handle(.launched(later: isLaterLaunch))
        guard !settling.isSettled else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { note in
                guard insertsTask(note) else { return }
                MainActor.assumeIsolated { handle(.addedTask) }
            },
            center.addObserver(forName: returnNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handle(.cameBack) }
            },
        ]
    }

    private static func handle(_ event: TipSettling.Event) {
        let settles = settling.handle(event)
        log.info("tips: \(String(describing: event), privacy: .public) → \(settles ? "settled" : "not yet", privacy: .public)")
        guard settles else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        Task { await HITTip.settled.donate() }
    }

    /// The app comes back from the background (iPhone, iPad) or from another app (Mac). Not the iPhone's
    /// `didBecomeActive`, which also follows a system alert such as the notification permission.
    nonisolated static var returnNotification: Notification.Name {
        #if os(macOS)
        NSApplication.didBecomeActiveNotification
        #else
        UIApplication.willEnterForegroundNotification
        #endif
    }

    nonisolated static func launchKey(storeName: String) -> String {
        storeName == ModelContainerFactory.mainStoreName ? "tips.launched" : "tips.launched.\(storeName)"
    }

    /// Notes this launch; true if an earlier launch on the same store was noted (a later launch).
    @discardableResult
    nonisolated static func recordLaunch(in defaults: UserDefaults = AppGroup.defaults,
                                         storeName: String = ModelContainerFactory.storeName) -> Bool {
        let key = launchKey(storeName: storeName)
        let earlier = defaults.bool(forKey: key)
        if !earlier { defaults.set(true, forKey: key) }
        return earlier
    }

    /// Whether a `ModelContext.didSave` inserted a task (not only a Group, label or filter, nor an edit).
    nonisolated static func insertsTask(_ note: Notification) -> Bool {
        // Observed as an array; the documentation says a set. Either is read, as `SyncSaveHints` does.
        let value = note.userInfo?[ModelContext.NotificationKey.insertedIdentifiers.rawValue]
        let inserted = value as? [PersistentIdentifier] ?? (value as? Set<PersistentIdentifier>).map { Array($0) } ?? []
        return inserted.contains { $0.entityName == String(describing: TaskItem.self) }
    }

    nonisolated static func shouldConfigure(environment: [String: String] = ProcessInfo.processInfo.environment,
                                            arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        environment["XCTestConfigurationFilePath"] == nil && !arguments.contains("-hideTips")
    }

    nonisolated static func showsAllForTesting(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        #if DEBUG
        arguments.contains("-showAllTips")
        #else
        false
        #endif
    }

    /// nil for the real store (TipKit's default place); "Tips-HITList-Development" for a side store.
    nonisolated static func datastoreFolderName(storeName: String) -> String? {
        guard storeName != ModelContainerFactory.mainStoreName else { return nil }
        let base = storeName.hasSuffix(".store") ? String(storeName.dropLast(".store".count)) : storeName
        return "Tips-\(base)"
    }

    // MARK: Show tips again

    nonisolated static func generationKey(storeName: String) -> String {
        storeName == ModelContainerFactory.mainStoreName ? "tips.generation" : "tips.generation.\(storeName)"
    }

    nonisolated static func generation(in defaults: UserDefaults = AppGroup.defaults,
                                       storeName: String = ModelContainerFactory.storeName) -> Int {
        defaults.integer(forKey: generationKey(storeName: storeName))
    }

    /// Settings → About → Show tips again: every tip is new again and shows the next time its moment comes.
    nonisolated static func showAgain(in defaults: UserDefaults = AppGroup.defaults,
                                      storeName: String = ModelContainerFactory.storeName) {
        let key = generationKey(storeName: storeName)
        defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
    }
}

/// When the person has settled in (brief 56), so Browse's and the board's tips may show: at once on a later
/// launch; on the first launch, once they have added a task and then come back to the app. Not the moment
/// the task is saved: a popover tip then would take the very next tap (the "+" again, or the new task).
struct TipSettling: Equatable {
    enum Event: Equatable { case launched(later: Bool), addedTask, cameBack }

    private(set) var hasTask = false
    private(set) var isSettled = false

    /// True once, for the event that settles it (the moment to donate `HITTip.settled`).
    mutating func handle(_ event: Event) -> Bool {
        guard !isSettled else { return false }
        switch event {
        case .launched(let later): isSettled = later
        case .addedTask: hasTask = true
        case .cameBack: isSettled = hasTask
        }
        return isSettled
    }
}
