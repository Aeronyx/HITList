import SwiftUI
import SwiftData
import CloudKit
import HITListCore

/// What an empty list says (brief 209, from a stranger's first ten minutes: review items 4 and 7).
///
/// - **A device still receiving its tasks says so** (`FirstImportWait`): an empty Today, Inbox or Upcoming says
///   "Bringing your tasks from iCloud. This can take a minute." in place of the all-clear, until this store's first
///   import (or the engine's first fetch) ends, or iCloud is off or signed out. It follows the sync's own state; no timer.
/// - **The iPhone says what to do first**: while the store holds no task at all, Today's line has a second line, the
///   "+" and an example; the Inbox says "Nothing here yet", never congratulating a person who has done nothing.
/// - **An empty saved filter** says no task matches it, rather than suggesting a task that would not.
///
/// Pure words here, so every case is a test; `EmptyListText` and `InboxZeroView` draw them.
enum EmptyListWords {
    /// Which list is empty.
    enum List: Equatable {
        case today, inbox, upcoming, completed, filter, sharedTasks, other
    }

    struct Words: Equatable {
        var title: String
        /// The second line; nil for none.
        var detail: String?
        /// The symbol over a card's title (iPad, Mac).
        var symbol: String = "checkmark.circle"
        /// The Inbox's tray carries its check and sparkles (an Inbox emptied by the person), or stands plain.
        var celebrates: Bool = false
    }

    static let bringing = "Bringing your tasks from iCloud. This can take a minute."
    static let bringingTitle = "Bringing your tasks from iCloud"
    static let bringingDetail = "This can take a minute."
    static let bringingSymbol = "icloud.and.arrow.down"
    /// iPhone, while the store holds no task at all: the second line under Today's.
    static let firstTask = "Tap + and type a task, like ‘Call mom tomorrow 5pm’."
    static let noMatch = "No task matches this filter."
    /// iPad and Mac: the example under a card's title.
    static let example = "Try: Call mom tomorrow 5pm p2 #Family"
    static let inboxHolds = "Dated tasks and tasks without a Group land here."

    /// The lists that wait for iCloud's tasks: what a person opens first on a new device.
    static func waitsForImport(_ list: List) -> Bool {
        list == .today || list == .inbox || list == .upcoming
    }

    /// The iPhone's grey line(s) under the large title.
    static func phone(_ list: List, storeIsEmpty: Bool, bringing: Bool) -> Words {
        if bringing, waitsForImport(list) { return Words(title: Self.bringing) }
        switch list {
        case .today: return Words(title: "All clear for today", detail: storeIsEmpty ? firstTask : nil)
        case .inbox: return Words(title: storeIsEmpty ? "Nothing here yet" : "Inbox zero")
        case .filter: return Words(title: noMatch)
        case .completed: return Words(title: "Nothing completed yet")
        case .sharedTasks: return Words(title: "No shared tasks yet")
        case .upcoming, .other: return Words(title: "No tasks")
        }
    }

    /// An iPad's or a Mac's card: a title, a line under it, a symbol.
    static func card(_ list: List, storeIsEmpty: Bool, bringing: Bool) -> Words {
        if bringing, waitsForImport(list) {
            return Words(title: bringingTitle, detail: bringingDetail, symbol: bringingSymbol)
        }
        switch list {
        case .today: return Words(title: "All clear for today", detail: example)
        case .inbox: return Words(title: storeIsEmpty ? "Nothing here yet" : "Inbox zero", detail: example)
        case .filter: return Words(title: "No tasks", detail: noMatch)
        case .completed: return Words(title: "Nothing completed yet", detail: "Completed tasks show up here.")
        case .sharedTasks:
            return Words(title: "No shared tasks yet",
                         detail: "Tasks you add here show up in everyone's lists. Choose who sees them in Sharing…")
        case .upcoming, .other: return Words(title: "No tasks", detail: example)
        }
    }

    /// The Inbox's own empty screen (`InboxZeroView`), every device.
    static func inbox(storeIsEmpty: Bool, bringing: Bool) -> Words {
        if bringing { return Words(title: bringingTitle, detail: bringingDetail, symbol: bringingSymbol) }
        if storeIsEmpty { return Words(title: "Nothing here yet", detail: inboxHolds) }
        return Words(title: "Inbox zero. Nice.", detail: "Everything has a home. " + inboxHolds, celebrates: true)
    }
}

/// Whether this store is still receiving its tasks from iCloud for the first time (brief 209, review item 4): what the
/// sync already publishes, read as it is, so the words follow it.
enum FirstImportWait {
    struct Signals: Equatable {
        /// SwiftData's mirror syncs this launch's store (`ModelContainerFactory.isCloudKitEnabled`). False on HITList's
        /// own engine, which opens the store without the mirror (`isOwnEngineEnabled` is that half: `onEngine`).
        var cloudKitEnabled: Bool
        /// The iCloud account, steadied; nil until the first check returns.
        var account: CKAccountStatus?
        /// The store syncs through HITList's own engine rather than SwiftData's mirror.
        var onEngine: Bool
        /// The engine's status is known (nil until it has started).
        var engineStarted: Bool = false
        /// The engine has finished a whole fetch since its memory began (`SyncStatus.firstFetchDone`).
        var engineFirstFetchDone: Bool = false
        /// The engine is held (no account, needs an update, the zone purged, storage full): it is not fetching.
        var engineHeld: Bool = false
        /// The mirror has finished an import on this store before (`CloudSyncMonitor.lastImportAt`, kept across
        /// launches, cleared when the store is reset or the account changes).
        var mirrorImportedBefore: Bool = false
        /// The mirror has ended an import in this launch, well or badly.
        var mirrorImportEndedThisLaunch: Bool = false
        /// The network as last reported (`CloudSyncMonitor.isOnline`); nil until the first path.
        var isOnline: Bool? = nil
        /// The store holds no task at all. A store that holds tasks has them already (a friend's store that has just
        /// moved to the engine starts its memory afresh, and its first fetch brings nothing new).
        var storeIsEmpty: Bool = true
    }

    /// Still waiting for the first import (review 1 of brief 209: true on both syncs): signed in (an unknown account
    /// says nothing), not known to be offline, the store empty; then on the engine, started and not held, before its
    /// first whole fetch; on the mirror, before its first import ends.
    static func isBringing(_ signals: Signals) -> Bool {
        guard signals.account == .available, signals.isOnline != false, signals.storeIsEmpty else { return false }
        if signals.onEngine {
            return signals.engineStarted && !signals.engineHeld && !signals.engineFirstFetchDone
        }
        return signals.cloudKitEnabled && !signals.mirrorImportedBefore && !signals.mirrorImportEndedThisLaunch
    }

    /// The signals now. A view that reads this is drawn again when any of them changes (each is observed).
    @MainActor
    static func signals(storeIsEmpty: Bool) -> Signals {
        let monitor = CloudSyncMonitor.shared
        let status = SyncEngineBoard.shared.status
        var held = false
        if let status, case .held = status.state { held = true }
        return Signals(cloudKitEnabled: ModelContainerFactory.isCloudKitEnabled, account: monitor.accountStatus,
                       onEngine: monitor.isOnEngine || ModelContainerFactory.isOwnEngineEnabled,
                       engineStarted: status != nil, engineFirstFetchDone: status?.firstFetchDone ?? false,
                       engineHeld: held, mirrorImportedBefore: monitor.lastImportAt != nil,
                       mirrorImportEndedThisLaunch: monitor.importEndedThisLaunch, isOnline: monitor.isOnline,
                       storeIsEmpty: storeIsEmpty)
    }

    /// Whether this device is still receiving its tasks. `-demoFirstImport YES` (Debug) says yes while the store is
    /// empty, for pictures.
    @MainActor
    static func isBringing(storeIsEmpty: Bool) -> Bool {
        #if DEBUG
        if demo { return storeIsEmpty }
        #endif
        return isBringing(signals(storeIsEmpty: storeIsEmpty))
    }

    #if DEBUG
    static let demo = ProcessInfo.processInfo.arguments.contains("-demoFirstImport")
    #endif
}

/// Reads whether the store holds any task at all, one row at most whatever its size, and hands it to `content`. Made
/// only where a list is empty, so a full list pays nothing for it.
struct StoreEmptiness<Content: View>: View {
    @Query private var any: [TaskItem]
    private let content: (Bool) -> Content

    init(@ViewBuilder content: @escaping (_ storeIsEmpty: Bool) -> Content) {
        var descriptor = FetchDescriptor<TaskItem>()
        descriptor.fetchLimit = 1
        _any = Query(descriptor)
        self.content = content
    }

    var body: some View { content(any.isEmpty) }
}

/// The iPhone's empty line under a list's large title, and its second line when there is one.
struct EmptyListText: View {
    let words: EmptyListWords.Words

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // No identifiers: UI tests find these lines by their words, as they always have.
            Text(words.title)
            if let detail = words.detail { Text(detail) }
        }
        .font(HITType.subheadline)
        .foregroundStyle(Theme.secondaryText)
    }
}
